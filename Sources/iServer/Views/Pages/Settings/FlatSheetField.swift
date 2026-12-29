import SwiftUI

struct ConnectionFieldGroup<Fields: View>: View {
    @ViewBuilder let fields: Fields

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 10) { fields }
        }
    }
}

/// The focus indicator follows the glass outline instead of the inner text rect.
struct GlassFieldFocus: View {
    let focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if focused {
            Capsule().strokeBorder(.tint, lineWidth: contrast == .increased ? 3 : 2)
                .allowsHitTesting(false)
        }
    }
}

struct FlatSheetField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var isSecure: Bool = false
    var symbol: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(focused ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(label)
                .font(.body.weight(.medium))
                .frame(width: 56, alignment: .leading)
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                RomanCredentialField(label, text: $text, isSecure: isSecure)
                    .frame(maxWidth: .infinity)
                    .focused($focused)
                    .privacySensitive()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 42)
        .glassEffect(.regular, in: .capsule)
        .overlay { GlassFieldFocus(focused: focused) }
        .contentShape(.capsule)
        .onTapGesture { focused = true }
    }
}

struct ModalSheetHeader: View {
    let title: String
    let disabled: Bool
    let onClose: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("关闭", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .help("关闭")
                .disabled(disabled)
        }
    }
}

/// Inline connectivity test readout inside connection Modal Sheets.
enum SheetVerificationFeedback: Equatable {
    case idle
    case running(String)
    case passed(milliseconds: Int)
    case failed(String)

    static func passed(since start: ContinuousClock.Instant) -> Self {
        let elapsed = (ContinuousClock.now - start).components
        let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
        return .passed(milliseconds: max(1, Int(ms)))
    }
}

struct SheetInlineFeedbackView: View {
    let feedback: SheetVerificationFeedback
    var onCopyDiagnostic: (() -> Void)? = nil

    @State private var copied = CopyFeedback()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch feedback {
        case .idle:
            EmptyView()
        case .running(let step):
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.small)
                Text(step)
                    .font(Theme.ui(12, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        case .passed(let ms):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.pillSuccessText)
                Text("验证通过 · \(ms) ms")
                    .font(Theme.figure(12, weight: .medium))
                    .foregroundStyle(Theme.pillSuccessText)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.pillDangerText)
                        .padding(.top, 1)
                    Text(message)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.pillDangerText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let onCopyDiagnostic {
                    Button {
                        onCopyDiagnostic()
                        copied.show()
                    } label: {
                        Label(copied.isVisible ? "已复制诊断摘要" : "复制诊断摘要", systemImage: copied.isVisible ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: copied.isVisible)
                }
            }
        }
    }
}
