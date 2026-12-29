import SwiftUI

/// A system toolbar item with an anchored popover, separate from the refresh action.
struct ServiceStatusButton: View {
    @Environment(AppModel.self) private var model
    var onSelectTab: (ContentView.Tab) -> Void
    @State private var detailPinned = false
    @State private var hoveredService: String?

    private var statusValue: String {
        if model.error != nil { return "连接异常" }
        if model.loading { return "正在刷新" }
        if model.isStale { return "数据可能已过期" }
        if !model.settings.bwhReady && !model.settings.xuiReady { return "未连接" }
        if model.overview.fetchedAt == nil { return "等待同步" }
        return "连接正常"
    }

    private var symbol: String {
        if model.error != nil { return "exclamationmark.triangle" }
        if model.isStale { return "clock.badge.exclamationmark" }
        return "waveform.path.ecg"
    }

    var body: some View {
        Button { detailPinned.toggle() } label: {
            Label("连接状态", systemImage: symbol)
        }
        .help("查看连接状态")
        .accessibilityValue(statusValue)
        .popover(isPresented: $detailPinned) {
            detailCard
        }
    }

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            serviceDetailRow(
                name: "Bandwagon",
                configured: model.settings.bwhReady,
                error: model.overview.bwh?.error,
                detail: bwhDetailText,
                target: model.settings.bwhReady ? .vps : .settings
            )

            CardDivider()

            serviceDetailRow(
                name: "3X-UI",
                configured: model.settings.xuiReady,
                error: model.overview.xui?.error,
                detail: xuiDetailText,
                target: model.settings.xuiReady ? .clients : .settings
            )

            CardDivider()

            HStack(spacing: 8) {
                Button("连接设置") {
                    detailPinned = false
                    onSelectTab(.settings)
                }
                .buttonStyle(.borderless)

                if model.error != nil {
                    Button("复制诊断") {
                        let targetService = model.overview.bwh?.error != nil ? "Bandwagon" : "3X-UI"
                        model.copyDiagnosticSummary(for: targetService)
                    }
                    .buttonStyle(.borderless)
                }

                Spacer(minLength: 4)

                Button("立即刷新") {
                    detailPinned = false
                    Task { await model.load() }
                }
                .buttonStyle(.link)
                .disabled(model.loading)
            }
        }
        .padding(16)
        .frame(width: 304)
    }

    private func serviceDetailRow(
        name: String,
        configured: Bool,
        error: String?,
        detail: String,
        target: ContentView.Tab
    ) -> some View {
        let dotColor: Color = {
            if !configured { return Theme.tertiaryText }
            if error != nil { return Theme.danger }
            return Theme.success
        }()

        return Button {
            detailPinned = false
            onSelectTab(target)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(name)
                            .font(Theme.ui(12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 6)
                        Text(configured ? (error == nil ? "正常" : "异常") : "未连接")
                            .font(Theme.ui(11.5, weight: .medium))
                            .foregroundStyle(
                                !configured
                                    ? Theme.tertiaryText
                                    : (error == nil ? Theme.pillSuccessText : Theme.pillDangerText)
                            )
                    }
                    Text(error ?? detail)
                        .font(Theme.ui(11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .monospacedDigit()
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(hoveredService == name ? Theme.rowHover : Color.clear, in: .rect(cornerRadius: 6))
        .onHover { hovering in
            if hovering {
                hoveredService = name
            } else if hoveredService == name {
                hoveredService = nil
            }
        }
    }

    private var bwhDetailText: String {
        guard model.settings.bwhReady else { return "点击前往设置绑定" }
        if let used = model.overview.bwh?.usedBytes,
           let quota = model.overview.bwh?.quotaBytes,
           quota > 0 {
            return "剩余 \(ByteFormat.string(max(0, quota - used)))"
        }
        return "已配置，等待数据同步"
    }

    private var xuiDetailText: String {
        guard model.settings.xuiReady else { return "点击前往设置连接" }
        if model.overview.xui?.onlineUnknown == true { return "在线状态未知" }
        if let online = model.overview.xui?.onlineCount,
           let total = model.overview.xui?.clientCount {
            return "在线 \(online) / \(total)"
        }
        return "已配置，等待数据同步"
    }
}
