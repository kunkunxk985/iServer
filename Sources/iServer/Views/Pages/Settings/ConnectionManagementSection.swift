import SwiftUI

/// Only the account actions differ between providers.
struct ConnectionManagementSection<Actions: View>: View {
    let summary: String
    let configuredText: String
    let error: String?
    let feedback: SheetVerificationFeedback
    let onCopyDiagnostic: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Circle()
                    .fill(error == nil ? Theme.success : Theme.danger)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary)
                        .font(Theme.ui(14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(error ?? configuredText)
                        .font(Theme.ui(12))
                        .foregroundStyle(error == nil ? Theme.secondaryText : Theme.pillDangerText)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
            }
            .padding(14)
            .background(Theme.sheetFieldFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )

            if feedback != .idle {
                SheetInlineFeedbackView(
                    feedback: feedback,
                    onCopyDiagnostic: onCopyDiagnostic
                )
                .transition(.opacity)
            }

            HStack(spacing: 12) { actions() }
        }
    }
}
