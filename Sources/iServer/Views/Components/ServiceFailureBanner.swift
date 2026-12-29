import SwiftUI

/// Keep the previous data visible while offering the appropriate recovery action.
struct ServiceFailureBanner: View {
    let service: String
    let needsSettings: Bool
    let error: String
    @Binding var selectedTab: ContentView.Tab
    @Environment(AppModel.self) private var model

    var body: some View {
        let failure = ServiceFailure(
            service: service,
            error: error,
            needsSettings: needsSettings
        )
        StatusBanner(
            title: failure.staleTitle,
            message: failure.message,
            icon: failure.icon,
            tint: Theme.pillWarningText,
            actionTitle: failure.actionTitle,
            action: {
                failure.resolve(
                    goToSettings: { selectedTab = .settings },
                    retry: { await model.load() }
                )
            },
            secondaryActionTitle: "复制诊断",
            secondaryAction: {
                model.copyDiagnosticSummary(for: service)
            }
        )
    }
}
