import SwiftUI

/// The Bandwagon refresh-failure banner, shared by Overview and VPS.
struct BandwagonFailureBanner: View {
    let error: String
    @Binding var selectedTab: ContentView.Tab
    @Environment(AppModel.self) private var model

    var body: some View {
        let failure = ServiceFailure(
            service: "Bandwagon",
            error: error,
            needsSettings: model.bwhNeedsSettings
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
                model.copyDiagnosticSummary(for: "Bandwagon")
            }
        )
    }
}
