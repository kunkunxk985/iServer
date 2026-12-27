import AppKit
import SwiftUI

/// Stand-in for the startup view only. See scripts/test-window.sh.
struct AppRootView: View {
    @Environment(AppModel.self) private var model
    @State private var welcome = true

    var body: some View {
        ZStack {
            if welcome {
                ConnectionOnboardingView {}
            } else {
                ContentView()
            }
        }
        .modifier(WindowAppearance(mode: model.settings.appearance))
        .task { await runChecks() }
    }

    private func runChecks() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "IServerWindowTest"),
              !defaults.bool(forKey: MenuBarPreference.key),
              let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path ==
                URL(fileURLWithPath: home).resolvingSymlinksInPath().path else {
            fail("Test home or menu bar isolation failed")
        }
        defaults.set(true, forKey: "BandwagonSidebarExpanded")
        model.settings.refreshSeconds = 0
        model.settings.autoUpdate = false
        await waitFor("the onboarding window") { NSApp.windows.contains { $0.isVisible && $0.frame.width >= 930 } }
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 930 }) else {
            fail("Missing main window")
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        await waitFor("a native secure field") { !controls(NSSecureTextField.self, in: window).isEmpty }
        let mac = Client(email: "mac@example.test", comment: "Desktop", used: 42, total: 100, online: true)
        let pad = Client(email: "pad@example.test", comment: "Tablet", used: 21, total: 100, online: false)
        model.overview.xui = XUIOverview(configured: true, clients: [mac, pad], onlineCount: 1, clientCount: 2)
        welcome = false
        await waitFor("native split view and toolbar") {
            window.isKeyWindow && window.toolbar?.isVisible == true && !controls(NSSplitView.self, in: window).isEmpty
        }
        for button: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            guard window.standardWindowButton(button)?.isHiddenOrHasHiddenAncestor == false else {
                fail("Missing standard window button \(button)")
            }
        }
        for (mode, expected): (AppearanceMode, NSAppearance.Name) in [(.dark, .darkAqua), (.light, .aqua)] {
            model.settings.appearance = mode
            await waitFor("appearance \(mode)") {
                window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == expected
            }
        }
        model.settings.appearance = .system
        await waitFor("system appearance") { NSApp.appearance == nil }
        for (key, code, tab): (String, UInt16, ContentView.Tab) in
            [("2", 19, .vps), ("3", 20, .clients), (",", 43, .settings), ("1", 18, .overview)] {
            shortcut(key, code, in: window)
            await waitFor(tab.title) { window.title == tab.title }
        }
        shortcut("f", 3, in: window)
        await waitFor("toolbar search focus") { model.searchFieldFocused }
        func rowCount() -> Int? {
            controls(NSTableView.self, in: window).first { $0.tableColumns.count == 6 }?.numberOfRows
        }
        await waitFor("client table") { rowCount() == 2 }
        model.clientListQuery = "tablet"
        await waitFor("filtered table") { rowCount() == 1 }
        model.clientListQuery = ""
        shortcut("k", 40, in: window)
        await waitFor("quick switcher") { model.showQuickSwitcher && model.quickSwitcherFocused }
        press("\u{1b}", code: 53, in: NSApp.keyWindow ?? window)
        await waitFor("closed switcher") { !model.quickSwitcherFocused && window.isKeyWindow }
        for expanded in [false, true] {
            shortcut("s", 1, in: window, modifiers: [.command, .control])
            await waitFor("sidebar expanded = \(expanded)") {
                defaults.bool(forKey: "BandwagonSidebarExpanded") == expanded
            }
            try? await Task.sleep(for: .milliseconds(350))
        }
        guard let table = controls(NSTableView.self, in: window).first(where: { $0.tableColumns.count == 6 }),
              window.makeFirstResponder(table) else { fail("Cannot focus client table") }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try? await Task.sleep(for: .milliseconds(180))
        press("\r", code: 36, in: window)
        await waitFor("client sheet via Return") {
            window.attachedSheet?.isKeyWindow == true && model.inspectedClientID == mac.id
        }
        if let sheet = window.attachedSheet {
            press("\u{1b}", code: 53, in: sheet)
        }
        await waitFor("dismissed client sheet via Escape") {
            window.attachedSheet == nil && model.inspectedClientID == nil
        }
        print("PASS native controls, appearance, menu shortcuts, search, table, sidebar and client sheet")
        exit(0)
    }

    private func controls<T: NSView>(_ type: T.Type, in window: NSWindow) -> [T] {
        guard let root = window.contentView?.superview else { return [] }
        var stack = [root]
        var matches: [T] = []
        while let view = stack.popLast() {
            if let control = view as? T { matches.append(control) }
            stack.append(contentsOf: view.subviews)
        }
        return matches
    }

    private func press(_ text: String, code: UInt16, in window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code
        ) else { fail("Missing key event") }
        NSApp.sendEvent(event)
    }

    private func shortcut(_ key: String, _ code: UInt16, in window: NSWindow,
                          modifiers: NSEvent.ModifierFlags = .command) {
        // SwiftUI refreshes commands lazily on menu open. Deliver only to the test app.
        guard let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { submenu in
            submenu.items.contains { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers }
        }), let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
        ) else { fail("No menu item for \(key)") }
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.delegate?.menuWillOpen?(menu)
        menu.update()
        menu.delegate?.menuDidClose?(menu)
        if NSApp.mainMenu?.performKeyEquivalent(with: event) != true { fail("Unhandled shortcut \(key)") }
    }

    private func waitFor(_ label: String, until predicate: () -> Bool) async {
        for _ in 0..<80 {
            try? await Task.sleep(for: .milliseconds(50))
            if predicate() { return }
        }
        print("Window state", NSApp.isActive, NSApp.windows.map { ($0.title, $0.isKeyWindow, $0.toolbar?.isVisible, controls(NSSplitView.self, in: $0).count) })
        fail("Timed out waiting for \(label)")
    }

    private func fail(_ message: String) -> Never {
        print("FAIL \(message)")
        exit(1)
    }
}
