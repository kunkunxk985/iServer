import Foundation

/// Only measure colors the app owns. Native sidebars, button text and controls
/// adapt to the system appearance. The reference surfaces cover a white sheet,
/// a standard window and the lightest/darkest ends of grouped content.
@main
struct ContrastRegression {
    struct HexPair {
        var light: UInt32
        var dark: UInt32
        var lightContrast: UInt32? = nil
        var darkContrast: UInt32? = nil
    }


    static func main() throws {
        let theme = try source("Sources/iServer/Views/DesignSystem/Theme.swift")
        for name in ["secondaryText", "tertiaryText", "pillSuccessText", "pillWarningText",
                     "pillDangerText", "pillAccentText", "chartDownload", "chartUpload"] {
            let color = try pair(theme, name)
            let floor = name.hasPrefix("chart") ? 3.0 : 4.5
            for background: UInt32 in [0xFFFFFF, 0xF5F5F5, 0xECECEC] {
                require(contrast(color.light, background) >= floor, "\(name) on light content")
            }
            for background: UInt32 in [0x1C1C1E, 0x232324, 0x323232] {
                require(contrast(color.dark, background) >= floor, "\(name) on dark content")
            }
            if name == "secondaryText" || name == "tertiaryText" {
                guard let light = color.lightContrast, let dark = color.darkContrast else {
                    print("FAIL missing high-contrast colors for \(name)")
                    exit(1)
                }
                require(contrast(light, 0xECECEC) > contrast(color.light, 0xECECEC) &&
                        contrast(dark, 0x323232) > contrast(color.dark, 0x323232),
                        "Increasing contrast should make \(name) more legible")
            }
        }
        print("PASS custom text and chart contrast in light, dark and increased contrast appearances")
    }

    private static func pair(_ source: String, _ name: String) throws -> HexPair {
        let pattern = "static let \(name) = dynamic\\(light: 0x([0-9A-Fa-f]{6}), dark: 0x([0-9A-Fa-f]{6})(?:, lightContrast: 0x([0-9A-Fa-f]{6}), darkContrast: 0x([0-9A-Fa-f]{6}))?\\)"
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..., in: source)
        guard let match = regex.firstMatch(in: source, range: range),
              let lightRange = Range(match.range(at: 1), in: source),
              let darkRange = Range(match.range(at: 2), in: source),
              let light = UInt32(source[lightRange], radix: 16),
              let dark = UInt32(source[darkRange], radix: 16) else {
            print("FAIL cannot parse \(name) from Theme.swift")
            exit(1)
        }
        var pair = HexPair(light: light, dark: dark)
        if let lightRange = Range(match.range(at: 3), in: source),
           let darkRange = Range(match.range(at: 4), in: source) {
            pair.lightContrast = UInt32(source[lightRange], radix: 16)
            pair.darkContrast = UInt32(source[darkRange], radix: 16)
        }
        return pair
    }

    private static func luminance(_ hex: UInt32) -> Double {
        func linear(_ channel: UInt32) -> Double {
            let v = Double(channel) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear((hex >> 16) & 0xFF)
            + 0.7152 * linear((hex >> 8) & 0xFF)
            + 0.0722 * linear(hex & 0xFF)
    }

    private static func contrast(_ fg: UInt32, _ bg: UInt32) -> Double {
        let a = luminance(fg), b = luminance(bg)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private static func source(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            print("FAIL \(message)")
            exit(1)
        }
    }
}
