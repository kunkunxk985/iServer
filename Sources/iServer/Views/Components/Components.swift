import SwiftUI

/// Full-width hairline separator used inside panels.
struct CardDivider: View {
    var body: some View {
        Divider()
    }
}

/// Inline utilization bar (0...1) on a subtle track.
struct UsageBar: View {
    var value: Double
    var tint: Color = Theme.accent
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.fill)
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: height)
    }
}

enum PillTone {
    case success, warning, danger, accent, neutral

    var color: Color {
        switch self {
        case .success: Theme.success
        case .warning: Theme.warning
        case .danger: Theme.danger
        case .accent: Theme.accent
        case .neutral: .secondary
        }
    }

    var textColor: Color {
        switch self {
        case .success: Theme.pillSuccessText
        case .warning: Theme.pillWarningText
        case .danger: Theme.pillDangerText
        case .accent: Theme.pillAccentText
        case .neutral: Theme.secondaryText
        }
    }
}

struct StatusPill: View {
    var title: String
    var tone: PillTone
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tone.color)
                .frame(width: 6, height: 6)
            Text(title)
                .font(Theme.ui(size, weight: .medium))
                .foregroundStyle(tone.textColor)
                .lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct SpecRow: Identifiable {
    var id: String { title }
    var icon: String
    var title: String
    var value: String
    var fraction: Double? = nil
}

func appendSpecRow(_ items: inout [SpecRow], icon: String, title: String, value: String?) {
    guard let value, !value.isEmpty, value != "—" else { return }
    items.append(SpecRow(icon: icon, title: title, value: value))
}

func usageLabel(total: Int?, used: Int?) -> String? {
    guard let total, total > 0 else { return nil }
    let totalText = ByteFormat.string(total)
    if let used, used > 0 {
        return "\(ByteFormat.string(used)) / \(totalText)"
    }
    return totalText
}

func usageFraction(total: Int?, used: Int?) -> Double? {
    guard let total, total > 0, let used, used > 0 else { return nil }
    return min(1, Double(used) / Double(total))
}

struct InfoCell: View {
    var icon: String
    var title: String
    var value: String
    var barFraction: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(width: 14)
            }
            .font(Theme.label)
            .foregroundStyle(Theme.secondaryText)
            .labelStyle(.titleAndIcon)

            Text(value)
                .font(Theme.figure(13, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(minHeight: 18)
                .textSelection(.enabled)
                .help(value)
            if let barFraction {
                UsageBar(value: barFraction, tint: barFraction < UsageThreshold.warn ? Theme.accent : UsageTint.color(for: barFraction), height: 4)
                    .frame(maxWidth: 200)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
