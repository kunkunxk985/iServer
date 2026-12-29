import AppKit
import SwiftUI
import WebKit
import Vision

/// Stand-in for the startup view only. See scripts/test-window.sh.
struct AppRootView: View {
    @Environment(AppModel.self) private var model
    @State private var welcome = true
    @State private var fixture: BandwagonWebAuthCoordinator?
    @State private var editing = false

    var body: some View {
        ZStack {
            if let fixture, !editing {
                BandwagonConnectionSheet(
                    onSetupComplete: {},
                    webAuth: fixture
                )
                .frame(width: 400)
            } else if welcome {
                ConnectionOnboardingView {}
            } else {
                ContentView()
            }
        }
        .sheet(isPresented: $editing) {
            if let fixture {
                BandwagonConnectionSheet(webAuth: fixture)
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
        // The fixture is launched from a shell and needs a key window for
        // keyboard navigation, including when the editor presents a sheet.
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        await waitFor("a focused test window with a native secure field") {
            window.isKeyWindow && !controls(NSSecureTextField.self, in: window).isEmpty
        }
        await checkLogin(in: window)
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
        await waitFor("system appearance and focused main window") {
            NSApp.appearance == nil && window.isKeyWindow && NSApp.isActive
        }
        for (key, code, tab): (String, UInt16, ContentView.Tab) in
            [("2", 19, .vps), ("3", 20, .clients), (",", 43, .settings), ("1", 18, .overview)] {
            await shortcut(key, code, in: window)
            await waitFor(tab.title) { window.title == tab.title }
        }
        await shortcut("f", 3, in: window)
        await waitFor("toolbar search focus") { model.searchFieldFocused }
        func rowCount() -> Int? {
            controls(NSTableView.self, in: window).first { $0.tableColumns.count == 6 }?.numberOfRows
        }
        await waitFor("client table") { rowCount() == 2 }
        func filterTop() -> CGFloat? {
            guard let picker = controls(NSSegmentedControl.self, in: window).first(where: { $0.segmentCount == 4 })
                else { return nil }
            return picker.convert(picker.bounds, to: nil).maxY
        }
        guard let top = filterTop(),
              let firstTable = controls(NSTableView.self, in: window).first(where: { $0.tableColumns.count == 6 }),
              !firstTable.usesAlternatingRowBackgroundColors else { fail("Unexpected client table appearance") }
        model.overview.xui?.error = "模拟连接中断"
        await waitFor("a stale-data banner above the original table") {
            guard let staleTop = filterTop() else { return false }
            return staleTop < top - 10 && rowCount() == 2 && firstTable.window === window
        }
        model.overview.xui?.error = nil
        await waitFor("banner removed without replacing the table") {
            guard let restoredTop = filterTop() else { return false }
            return abs(restoredTop - top) < 1 && firstTable.window === window
        }
        print("PASS stale client data stays visible through a connection error")
        model.clientListFilter = ClientFilter.off.rawValue
        await waitFor("empty filter keeps columns") { rowCount() == 0 }
        try? await Task.sleep(for: .milliseconds(250))
        guard let emptyTop = filterTop(), abs(emptyTop - top) < 1,
              firstTable.window === window else { fail("Empty client filter moved or replaced the table") }
        model.clientListFilter = ClientFilter.all.rawValue
        await waitFor("restored client table") { rowCount() == 2 }
        model.clientListQuery = "tablet"
        await waitFor("filtered table") { rowCount() == 1 }
        press("\r", code: 36, in: window)
        await waitFor("search Return focuses its first result") {
            !model.searchFieldFocused && firstTable.selectedRow == 0 && model.inspectedClientID == nil
        }
        press("\u{1b}", code: 53, in: window)
        await waitFor("table Escape leaves the search intact") {
            firstTable.selectedRow == -1 && model.clientListQuery == "tablet"
        }
        model.clientListFilter = ClientFilter.warn.rawValue
        await waitFor("empty intersection") { rowCount() == 0 && model.clientListQuery == "tablet" }
        await shortcut("3", 20, in: window)
        await waitFor("all clients shortcut resets the search and filter") {
            rowCount() == 2 && !model.clientList.isFiltered
        }
        model.clientListQuery = "tablet"
        await waitFor("filtered before quick switch") { rowCount() == 1 }
        await shortcut("k", 40, in: window)
        await waitFor("quick switch search field") { model.quickSwitcherFocused }
        guard let popover = NSApp.keyWindow, let editor = popover.firstResponder as? NSTextView else {
            fail("Missing quick switch field editor")
        }
        editor.insertText("在线", replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(150))
        press("\r", code: 36, in: popover)
        await waitFor("quick switch prioritizes a requested filter over a matching person") {
            !model.showQuickSwitcher && model.inspectedClientID == nil && model.clientList.filter == .online &&
                model.clientListQuery.isEmpty && rowCount() == 1 && window.isKeyWindow
        }
        await shortcut("3", 20, in: window)
        await waitFor("restored list after quick switch") { rowCount() == 2 }
        await shortcut("k", 40, in: window)
        await waitFor("quick switch command list") { model.quickSwitcherFocused }
        guard let commands = NSApp.keyWindow, let field = commands.firstResponder as? NSTextView else {
            fail("Missing command field editor")
        }
        field.insertText("筛选", replacementRange: field.selectedRange())
        try? await Task.sleep(for: .milliseconds(150))
        press("\u{f700}", code: 126, in: commands)
        try? await Task.sleep(for: .milliseconds(100))
        press("\r", code: 36, in: commands)
        await waitFor("quick switch wraps to the last filter") {
            !model.showQuickSwitcher && model.clientList.filter == .off && rowCount() == 0 && window.isKeyWindow
        }
        await shortcut("3", 20, in: window)
        await waitFor("restored list after keyboard filtering") { rowCount() == 2 }
        print("PASS search result focus, Escape, explicit navigation and quick switch filter commands")
        await shortcut("k", 40, in: window)
        await waitFor("quick switcher") { model.showQuickSwitcher && model.quickSwitcherFocused }
        press("\u{1b}", code: 53, in: NSApp.keyWindow ?? window)
        await waitFor("closed switcher") { !model.quickSwitcherFocused && window.isKeyWindow }
        for expanded in [false, true] {
            await shortcut("s", 1, in: window, modifiers: [.command, .control])
            await waitFor("sidebar expanded = \(expanded)") {
                defaults.bool(forKey: "BandwagonSidebarExpanded") == expanded
            }
            try? await Task.sleep(for: .milliseconds(350))
        }
        guard let table = controls(NSTableView.self, in: window).first(where: { $0.tableColumns.count == 6 }),
              window.makeFirstResponder(table) else { fail("Cannot focus client table") }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try? await Task.sleep(for: .milliseconds(180))
        await checkTableResizing(table, in: window)
        press("\r", code: 36, in: window)
        await waitFor("client sheet via Return") {
            window.attachedSheet?.isKeyWindow == true && model.inspectedClientID == mac.id
        }
        if let sheet = window.attachedSheet {
            guard AppUpdateCenter.shared.interactionInProgress else {
                fail("The automatic updater did not notice the open client sheet")
            }
            press("\u{1b}", code: 53, in: sheet)
        }
        await waitFor("dismissed client sheet via Escape") {
            window.attachedSheet == nil && model.inspectedClientID == nil
        }
        await waitFor("automatic updates allowed after sheet dismissal") {
            !AppUpdateCenter.shared.interactionInProgress
        }
        print("PASS automatic updates pause while a sheet is visible")
        await checkCopyFeedback()
        print("PASS native controls, appearance, menu shortcuts, search, table, sidebar and client sheet")
        exit(0)
    }

    private func checkCopyFeedback() async {
        let feedback = CopyFeedback()
        feedback.show(for: .milliseconds(50))
        feedback.show(for: .seconds(3))
        try? await Task.sleep(for: .milliseconds(120))
        guard feedback.isVisible else { fail("An earlier copy reset the new feedback") }
        feedback.clear()
        guard !feedback.isVisible else { fail("Feedback did not clear") }

        let value = "https://example.invalid/sub/only-a-fixture"
        guard let image = QRCodeView.exportImage(for: value),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cg.width == 480, cg.height == 480 else { fail("Wrong QR export dimensions") }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        do {
            try VNImageRequestHandler(cgImage: cg).perform([request])
        } catch { fail("Cannot inspect QR image: \(error)") }
        guard request.results?.first?.payloadStringValue == value else { fail("Exported QR did not round trip") }
        print("PASS copy feedback and 480 × 480 QR code decoded by Vision")
    }

    private func checkTableResizing(_ table: NSTableView, in window: NSWindow) async {
        guard let visible = window.screen?.visibleFrame, visible.width >= 1600,
              let list = table.enclosingScrollView else { return }
        let original = window.frame
        var wide = original
        wide.origin.x = visible.minX
        wide.size.width = min(visible.width, 2200)
        window.setFrame(wide, display: true)
        await waitFor("the client summary beside the table") {
            let edge = list.convert(list.bounds, to: nil).maxX
            return self.controls(NSScrollView.self, in: window).contains { scroll in
                !scroll.isHiddenOrHasHiddenAncestor && scroll.bounds.width >= 380 &&
                    scroll.convert(scroll.bounds, to: nil).minX > edge
            }
        }
        guard table.window === window, table.selectedRow == 0, model.inspectedClientID == nil,
              list.bounds.width <= 1350, table.tableColumns[1].width < list.bounds.width * 0.6 else {
            fail("Wide table lost its selection or stretched the name past the summary")
        }
        window.setFrame(original, display: true)
        await waitFor("the selected row after restoring the window") {
            table.window === window && table.selectedRow == 0 &&
                table.visibleRect.width >= table.bounds.width - 1
        }
        print("PASS wide client summary, column width and selection across resizing")
    }

    private func checkLogin(in window: NSWindow) async {
        let port = UserDefaults.standard.integer(forKey: "IServerFixturePort")
        guard port > 0 else { fail("Missing loopback port") }
        let directory = ProcessInfo.processInfo.environment["ISERVER_TEST_IMAGES"].map { URL(fileURLWithPath: $0) }
        func preview(_ name: String, _ target: NSWindow) async {
            guard let directory else { return }
            try? await Task.sleep(for: .milliseconds(400))
            await DevSnapshot.capture(to: directory.appendingPathComponent("\(name).png"), window: target)
        }
        if directory != nil {
            let initial = window.contentLayoutRect.size
            window.setContentSize(NSSize(width: 930, height: 630))
            for appearance in [AppearanceMode.light, .dark] {
                model.settings.appearance = appearance
                await preview("welcome-\(appearance)", window)
            }
            model.settings.appearance = .system
            window.setContentSize(initial)
        }
        func auth(_ name: String) -> BandwagonWebAuthCoordinator {
            let url = URL(string: "http://127.0.0.1:\(port)/clientarea.php?scenario=\(name)")!
            return BandwagonWebAuthCoordinator(loginURL: url)
        }
        let login = auth("multiple")
        fixture = login
        await waitFor("test login editor") { !controls(NSSecureTextField.self, in: window).isEmpty }
        try? await Task.sleep(for: .milliseconds(180))
        guard let email = controls(NSTextField.self, in: window).first(where: { $0.accessibilityLabel() == "邮箱" }),
              let pass = controls(NSSecureTextField.self, in: window).first else {
            fail("Missing native credential fields")
        }
        guard window.makeFirstResponder(email), let emailEditor = email.currentEditor() as? NSTextView else {
            fail("Email field is not focusable")
        }
        emailEditor.selectAll(nil)
        emailEditor.insertText("tester@example.test", replacementRange: emailEditor.selectedRange())
        press("\t", code: 48, in: window)
        await waitFor("secure field via Tab") { pass.currentEditor() != nil }
        guard let passwordEditor = pass.currentEditor() as? NSTextView else { fail("Missing password editor") }
        passwordEditor.insertText("fixture-password", replacementRange: passwordEditor.selectedRange())

        try? await Task.sleep(for: .milliseconds(150))
        press("\r", code: 36, in: window)
        await waitFor("email verification sheet") { login.isTimeoutPaused && window.attachedSheet?.isVisible == true }
        guard let sheet = window.attachedSheet, let view = login.webView,
              view.url?.host == "127.0.0.1", pass.stringValue.isEmpty else { fail("Missing isolated login page") }
        await waitFor("the native verification input") {
            login.codeStatus == .available && sheet.firstResponder is NSTextView
        }
        guard view.window == nil && controls(WKWebView.self, in: sheet).isEmpty else {
            fail("Email verification must keep the provider page out of the native sheet")
        }
        await preview("device", sheet)
        if directory != nil {
            sheet.appearance = NSAppearance(named: .aqua)
            await preview("device-light", sheet)
            sheet.appearance = nil
        }
        press("1", code: 18, in: sheet)
        press("\r", code: 36, in: sheet)
        await waitFor("wrong verification code with retry") {
            login.codeStatus == .invalid && sheet.firstResponder is NSTextView
        }
        await preview("retry", sheet)
        for (digit, key): (String, UInt16) in [("6", 22), ("5", 23), ("4", 21), ("3", 20), ("2", 19), ("1", 18)] {
            press(digit, code: key, in: sheet)
        }
        await preview("filled", sheet)
        press("\r", code: 36, in: sheet)
        await waitFor("host selection after verification") {
            if case .choosingHost = login.phase { return window.attachedSheet == nil }
            return false
        }
        await preview("hosts", window)
        fixture = nil
        await waitFor("cancelled host selection") { login.phase == .idle }

        let settings = auth("cancel")
        fixture = settings
        editing = true
        await waitFor("settings editor") { window.attachedSheet?.isKeyWindow == true }
        guard let editor = window.attachedSheet else { fail("No editor") }
        await preview("settings", editor)
        var password = "fixture-password"
        settings.startLogin(email: "tester@example.test", password: &password)
        await waitFor("settings verification sheet") {
            settings.isTimeoutPaused && editor.attachedSheet?.isKeyWindow == true
        }
        guard let modal = editor.attachedSheet else { fail("Missing nested sheet") }
        press("\u{1b}", code: 53, in: modal)
        await waitFor("cancel from verification") {
            settings.phase == .idle && editor.attachedSheet == nil && settings.webView == nil
        }
        editing = false
        await waitFor("dismissed editor") { window.attachedSheet == nil }
        fixture = nil
        print("PASS native login fields, Return, email sheets, host picker and Escape cancellation")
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
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }

    private func shortcut(_ key: String, _ code: UInt16, in window: NSWindow,
                          modifiers: NSEvent.ModifierFlags = .command) async {
        if !window.isKeyWindow || !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            await waitFor("a key window before ⌘\(key)") { window.isKeyWindow && NSApp.isActive }
        }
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
        for attempt in 0..<80 {
            try? await Task.sleep(for: .milliseconds(50))
            if predicate() { return }
            // A shell-launched test can lose activation when a sheet changes.
            // Always verify activation before sending the next shortcut.
            if [10, 40].contains(attempt), !NSApp.isActive,
               let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !$0.isSheet }) {
                NSApp.activate(ignoringOtherApps: true)
                var target = window
                while let sheet = target.attachedSheet { target = sheet }
                target.makeKeyAndOrderFront(nil)
            }
        }
        print("Window state", NSApp.isActive, NSApp.windows.map { ($0.title, $0.isKeyWindow, $0.toolbar?.isVisible, controls(NSSplitView.self, in: $0).count) })
        fail("Timed out waiting for \(label)")
    }

    private func fail(_ message: String) -> Never {
        print("FAIL \(message)")
        exit(1)
    }
}
