import SwiftUI

struct PanelHeader<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(Theme.heading)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.label)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct PanelLink: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.forward").imageScale(.small)
            }
            .font(.callout)
        }
        .buttonStyle(.link)
        .fixedSize()
    }
}

extension View {
    func insetSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.insetRadius, style: .continuous)
        return background(Theme.insetSurface, in: shape)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

struct RingMeter: View {
    var progress: Double
    var label: String
    var tint: Color = Theme.accent
    var track: Color = Theme.fill
    var size: CGFloat = 104
    var lineWidth: CGFloat = 8
    var labelSize: CGFloat = 21
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if size >= 90 {
                    Text("已用").font(.caption).foregroundStyle(.secondary)
                }
                Text(label)
                    .font(labelSize >= 20 ? Theme.number(labelSize) : Theme.figure(labelSize))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .frame(width: size - lineWidth * 2)
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: label)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("套餐已用 \(label)")
    }
}

struct HeroFigureText: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: String
    var size: CGFloat = 20
    var unitColor: Color = Theme.secondaryText

    private var parts: (figure: String, unit: String?) {
        for unit in [" TB", " GB", " MB", " KB", " 天"] where value.hasSuffix(unit) {
            return (String(value.dropLast(unit.count)), String(unit.dropFirst()))
        }
        return (value, nil)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(parts.figure)
                .font(Theme.number(size, weight: .semibold))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: parts.figure)
            if let unit = parts.unit {
                Text(unit)
                    .font(Theme.ui(size * 0.52, weight: .medium))
                    .foregroundStyle(unitColor)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .frame(minHeight: ceil(size * 1.16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value)
    }
}

struct StatDivider: View {
    var height: CGFloat = 30

    var body: some View {
        Divider().frame(height: height)
    }
}
