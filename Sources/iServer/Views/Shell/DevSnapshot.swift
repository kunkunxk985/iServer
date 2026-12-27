import AppKit
import ScreenCaptureKit
import SwiftUI

/// Opt-in developer snapshots. Capture only this process's document window so
/// the native toolbar, sidebar material, window buttons and sheets render together.
/// Set ISERVER_SNAPSHOT_DIR on the executable directly. See README for usage.
@MainActor
enum DevSnapshot {
    static let directory: URL? = ProcessInfo.processInfo.environment["ISERVER_SNAPSHOT_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }

    static func run(model: AppModel, select: (ContentView.Tab) -> Void) async {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Optional wide-window check: ISERVER_SNAPSHOT_WIDTH=1800 and so on.
        if let width = ProcessInfo.processInfo.environment["ISERVER_SNAPSHOT_WIDTH"].flatMap(Double.init),
           let window = mainWindow {
            window.setContentSize(NSSize(width: width, height: window.contentLayoutRect.height))
        }
        // Wait for the first refresh to settle so pages show data, not spinners.
        for _ in 0..<120 where model.overview.fetchedAt == nil && model.overview.bwh?.error == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        while model.loading { try? await Task.sleep(for: .milliseconds(250)) }

        for tab in ContentView.Tab.allCases {
            select(tab)
            try? await Task.sleep(for: .milliseconds(900))
            await capture(to: directory.appendingPathComponent("\(tab.rawValue).png"))
            // Long pages get a second shot scrolled to the end.
            if scrollToBottom() {
                try? await Task.sleep(for: .milliseconds(500))
                await capture(to: directory.appendingPathComponent("\(tab.rawValue)-bottom.png"))
            }
        }
        // The menu bar panel is its own window that only exists while open, so
        // render the view directly.
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let renderer = ImageRenderer(content: MenuBarPanel()
            .background(Theme.canvas)
            .environment(model)
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent("menubar.png"))
        }

        // Allow time for the details sheet and its subscription data to appear.
        if let client = model.overview.xui?.clients?.first {
            select(.clients)
            model.inspectedClientID = client.id
            try? await Task.sleep(for: .seconds(4))
            await capture(to: directory.appendingPathComponent("client-inspector.png"))
            model.inspectedClientID = nil
        }
        NSApp.terminate(nil)
    }

    /// The document window, skipping the menu bar item's status window and sheets.
    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && !$0.isSheet && $0.contentView != nil && $0.frame.width > 600 }
    }

    private static func scrollToBottom() -> Bool {
        guard let root = mainWindow?.contentView else { return false }
        var best: NSScrollView?
        var stack: [NSView] = [root]
        while let view = stack.popLast() {
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               document.frame.height > scroll.contentView.bounds.height + 1,
               document.frame.height > (best?.documentView?.frame.height ?? 0) {
                best = scroll
            }
            stack.append(contentsOf: view.subviews)
        }
        guard let scroll = best, let document = scroll.documentView else { return false }
        let maxY = document.isFlipped ? document.frame.height - scroll.contentView.bounds.height : 0
        scroll.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        scroll.reflectScrolledClipView(scroll.contentView)
        return true
    }

    static func capture(to url: URL, window target: NSWindow? = nil) async {
        guard let window = target ?? mainWindow else {
            NSLog("DevSnapshot: no window to capture (\(NSApp.windows.count) windows)")
            return
        }
        do {
            let content = try await SCShareableContent.currentProcess
            guard let ownWindow = content.windows.first(where: { $0.windowID == window.windowNumber }) else {
                NSLog("DevSnapshot: main window is not on screen")
                return
            }
            let config = SCStreamConfiguration()
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.width = Int(window.frame.width * window.backingScaleFactor)
            config.height = Int(window.frame.height * window.backingScaleFactor)
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: ownWindow),
                configuration: config
            )
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        } catch {
            NSLog("DevSnapshot: capture failed: \(error)")
        }
    }
}
