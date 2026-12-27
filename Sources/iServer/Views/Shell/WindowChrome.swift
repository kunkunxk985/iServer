import AppKit
import SwiftUI

/// Leave both preferences unset in System mode. AppKit then updates its own
/// controls and materials, including the toolbar, sheets and menu bar panel.
struct WindowAppearance: ViewModifier {
    var mode: AppearanceMode

    private var scheme: ColorScheme? {
        if ProcessInfo.processInfo.environment["ISERVER_SNAPSHOT_APPEARANCE"] == "dark" {
            return .dark
        }
        switch mode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(scheme)
            .onChange(of: scheme, initial: true) { _, newValue in
                NSApp.appearance = newValue.flatMap {
                    NSAppearance(named: $0 == .dark ? .darkAqua : .aqua)
                }
            }
    }
}
