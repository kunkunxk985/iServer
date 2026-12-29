import AppKit
import SwiftUI

/// Use the system font and the user's accent. Only the chart and status colors
/// need dedicated pairs for legibility on light and dark backgrounds.
enum Theme {
    // MARK: Colour

    static let accent = Color.accentColor
    static let badgeGlyph = Color(nsColor: .windowBackgroundColor)
    static let qrPaper = Color.white

    static let success = dynamic(light: 0x1E9E5A, dark: 0x3DC47E)
    static let warning = dynamic(light: 0xC97A0A, dark: 0xF0A73A)
    static let danger = dynamic(light: 0xD93B3B, dark: 0xF26B6B)

    static let pillSuccessText = dynamic(light: 0x157347, dark: 0x3DC47E)
    static let pillWarningText = dynamic(light: 0x8A5A00, dark: 0xF0A73A)
    static let pillDangerText = dynamic(light: 0xB3261E, dark: 0xFF7971)
    static let pillAccentText = dynamic(light: 0x1F56C9, dark: 0x7FA8F8)

    static let secondaryText = dynamic(light: 0x595959, dark: 0xC6C6C6, lightContrast: 0x4A4A4A, darkContrast: 0xDEDEDE)
    static let tertiaryText = dynamic(light: 0x686868, dark: 0x9F9F9F, lightContrast: 0x525252, darkContrast: 0xBDBDBD)

    // Content floats below system toolbars. No separate sidebar or titlebar fill.
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let underPage = Color(nsColor: .underPageBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor).opacity(0.55)
    static let border = Color(nsColor: .separatorColor)
    static let fill = Color(nsColor: .quaternaryLabelColor)
    static let insetSurface = Color.primary.opacity(0.05)
    static let rowHover = Color.primary.opacity(0.055)
    static let sidebarSelection = accent.opacity(0.12)
    static let sheetFieldFill = insetSurface
    static let subtleButtonFill = insetSurface

    // MARK: - Chart series
    static let chartDownload = dynamic(light: 0x1478ED, dark: 0x459CFF)
    static let chartUpload = dynamic(light: 0x008C86, dark: 0x50D5D1)

    static let downloadArea = LinearGradient(
        colors: [chartDownload.opacity(0.21), chartDownload.opacity(0.015)],
        startPoint: .top, endPoint: .bottom
    )
    static let uploadArea = LinearGradient(
        colors: [chartUpload.opacity(0.19), chartUpload.opacity(0.015)],
        startPoint: .top, endPoint: .bottom
    )

    // MARK: - Content metrics

    static let panelRadius: CGFloat = 12
    static let dashboardRadius: CGFloat = 16
    static let controlRadius: CGFloat = 7
    static let insetRadius: CGFloat = 10
    static let pagePadding: CGFloat = 26
    static let connectionSheetWidth: CGFloat = 464
    static let detailSheetWidth: CGFloat = 506
    static let quickSwitcherWidth: CGFloat = 490
    static let overviewClientRowHeight: CGFloat = 37
    static let gap: CGFloat = 16

    // MARK: - Typography

    static let label: Font = .callout
    static let heading: Font = .title3.weight(.semibold)

    static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func figure(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }

    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight)
    }

    private static var increasedContrast: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    private static func dynamic(
        light: UInt32, dark: UInt32,
        lightContrast: UInt32? = nil, darkContrast: UInt32? = nil
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex: UInt32
            switch (isDark, increasedContrast) {
            case (false, true): hex = lightContrast ?? light
            case (true, true): hex = darkContrast ?? dark
            case (false, false): hex = light
            case (true, false): hex = dark
            }
            return NSColor(hex: hex)
        })
    }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
