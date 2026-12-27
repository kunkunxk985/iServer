import SwiftUI

/// Use the AppKit field's own bezel, selection and keyboard focus ring.
struct FlatSheetField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var isSecure: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .frame(width: 68, alignment: .trailing)
            RomanCredentialField(label, text: $text, placeholder: placeholder, isSecure: isSecure)
                .frame(maxWidth: .infinity)
        }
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
}

struct SheetInlineFeedbackView: View {
    let feedback: SheetVerificationFeedback
    var onCopyDiagnostic: (() -> Void)? = nil

    @State private var copied = false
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
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copied = false
                        }
                    } label: {
                        Label(copied ? "已复制诊断摘要" : "复制诊断摘要", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: copied)
                }
            }
        }
    }
}
