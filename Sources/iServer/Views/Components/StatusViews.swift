import SwiftUI

/// Restrained, unified centered macOS full-page state card covering:
/// 1. 未绑定 / 未配置 (`isNeutral == true`)
/// 2. 网络 / 代理异常 (`tint == Theme.pillWarningText`)
/// 3. Keychain 拒绝访问 (`icon == "key.slash"`)
///
/// Features a clean centered badge, concise title & description, clear primary CTA,
/// optional secondary action (e.g. `"手动输入 API"`), and optional one-click
/// sanitized diagnostic copy (`"复制诊断摘要"`).
struct StatusCard: View {
    let title: String
    let message: String
    let icon: String
    let tint: Color
    let action: (() -> Void)?
    let actionTitle: String?
    var secondaryActionTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil
    var onCopyDiagnostic: (() -> Void)? = nil

    @State private var copiedDiagnostic = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        message: String,
        icon: String,
        tint: Color,
        action: (() -> Void)? = nil,
        actionTitle: String? = nil,
        secondaryActionTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil,
        onCopyDiagnostic: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.icon = icon
        self.tint = tint
        self.action = action
        self.actionTitle = actionTitle
        self.secondaryActionTitle = secondaryActionTitle
        self.secondaryAction = secondaryAction
        self.onCopyDiagnostic = onCopyDiagnostic
    }

    private var isNeutral: Bool {
        tint == .secondary || tint == Theme.secondaryText
    }

    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 38))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isNeutral ? Theme.secondaryText : tint)
                .padding(.bottom, 4)

            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text(message)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
                .lineSpacing(3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            if (action != nil && actionTitle?.isEmpty == false) || (secondaryAction != nil && secondaryActionTitle?.isEmpty == false) {
                HStack(spacing: 10) {
                    if let action, let actionTitle, !actionTitle.isEmpty {
                        Button(actionTitle, action: action)
                            .buttonStyle(.borderedProminent)
                    }
                    if let secondaryAction, let secondaryActionTitle, !secondaryActionTitle.isEmpty {
                        Button(secondaryActionTitle, action: secondaryAction)
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 6)
            }

            if let onCopyDiagnostic {
                Button {
                    onCopyDiagnostic()
                    copiedDiagnostic = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copiedDiagnostic = false
                    }
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: copiedDiagnostic ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(copiedDiagnostic ? "已复制脱敏诊断摘要" : "复制诊断摘要")
                            .font(Theme.ui(11.5, weight: .medium))
                    }
                    .foregroundStyle(copiedDiagnostic ? Theme.pillSuccessText : Theme.tertiaryText)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: copiedDiagnostic)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 34)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One-line failure notice for a page that can keep showing its last good data.
struct StatusBanner: View {
    var title: String
    var message: String = ""
    var icon: String
    var tint: Color
    var actionTitle: String?
    var action: (() -> Void)?
    var secondaryActionTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil
    var trailingText: String?

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(message.isEmpty ? Theme.ui(13, weight: .medium) : Theme.ui(12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(message.isEmpty ? 3 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                if !message.isEmpty {
                    Text(message)
                        .font(Theme.ui(11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 10)

            if let trailingText {
                Text(trailingText)
                    .font(Theme.ui(12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }

            if let secondaryAction, let secondaryActionTitle, !secondaryActionTitle.isEmpty {
                Button(secondaryActionTitle, action: secondaryAction)
                    .buttonStyle(.borderless)
            }

            if let action, let actionTitle, !actionTitle.isEmpty {
                Button(actionTitle, action: action)
                    .buttonStyle(.link)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        )
    }
}

struct CenterWhenShort: ViewModifier {
    var enabled: Bool
    var reserving: CGFloat = 0

    func body(content: Content) -> some View {
        if enabled {
            content.containerRelativeFrame(.vertical, alignment: .center) { length, _ in
                max(0, length - reserving)
            }
        } else {
            content
        }
    }
}
