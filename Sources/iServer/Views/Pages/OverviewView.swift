import AppKit
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Binding var selectedTab: ContentView.Tab

    init(selectedTab: Binding<ContentView.Tab>) {
        _selectedTab = selectedTab
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = DashboardLayout(size: geometry.size)
            let specs = specItems
            let paired = layout.wide && !specs.isEmpty && model.overview.bwh?.usedBytes != nil
            ScrollView {
                VStack(alignment: .leading, spacing: layout.gap) {
                    if paired {
                        HStack(alignment: .top, spacing: layout.gap) {
                            bwhSection(layout)
                            serverSummary(specs, layout: layout)
                                .frame(width: layout.rankingWidth)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        bwhSection(layout)
                    }
                    xuiSection
                    activitySection(layout)
                    if !paired && !specs.isEmpty {
                        serverSummary(specs, layout: layout)
                    }
                }
                .frame(maxWidth: layout.width, alignment: .leading)
                .padding(.vertical, layout.gap)
                .modifier(CenterWhenShort(enabled: !pageHasSubstance, reserving: 40))
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var pageHasSubstance: Bool {
        if showsBandwagonSkeleton { return true }
        return model.overview.bwh?.usedBytes != nil || model.overview.xui?.clients?.isEmpty == false
    }

    private var showsBandwagonSkeleton: Bool {
        model.settings.bwhReady &&
        model.bwhLoading &&
        model.overview.bwh?.usedBytes == nil &&
        model.overview.bwh?.error == nil
    }

    // MARK: - Bandwagon 套餐与用量

    @ViewBuilder
    private func bwhSection(_ layout: DashboardLayout) -> some View {
        let bwh = model.overview.bwh
        if !model.settings.bwhReady {
            if let keychainWarning = model.credentialAccessWarning {
                StatusCard(
                    title: "钥匙串凭据访问受限",
                    message: keychainWarning,
                    icon: "key.slash",
                    tint: Theme.pillWarningText,
                    action: { Task { await model.retryCredentialRestore() } },
                    actionTitle: "重新读取",
                    secondaryActionTitle: "输入 API 密钥…",
                    secondaryAction: {
                        model.pendingSettingsAction = .bandwagonManual
                        selectedTab = .settings
                    },
                    onCopyDiagnostic: { model.copyDiagnosticSummary(for: "Keychain") }
                )
            } else {
                StatusCard(
                    title: "连接 Bandwagon",
                    message: "登录 Bandwagon 账号或填写 API 密钥，即可查看套餐用量和服务器状态。",
                    icon: "globe",
                    tint: .secondary,
                    action: {
                        model.pendingSettingsAction = .bandwagonLogin
                        selectedTab = .settings
                    },
                    actionTitle: "账号登录…",
                    secondaryActionTitle: "输入 API 密钥…",
                    secondaryAction: {
                        model.pendingSettingsAction = .bandwagonManual
                        selectedTab = .settings
                    }
                )
            }
        } else if bwh?.usedBytes != nil {
            VStack(alignment: .leading, spacing: 12) {
                if layout.wide {
                    PanelHeader(title: "套餐用量")
                }
                if let error = bwh?.error {
                    ServiceFailureBanner(service: "Bandwagon", needsSettings: model.bwhNeedsSettings, error: error, selectedTab: $selectedTab)
                }
                QuotaSummary()
            }
            .dashboardPanel(inset: layout.inset)
        } else if let error = bwh?.error {
            let failure = ServiceFailure(service: "Bandwagon", error: error, needsSettings: model.bwhNeedsSettings)
            StatusCard(
                title: failure.title,
                message: failure.message,
                icon: failure.icon,
                tint: Theme.pillWarningText,
                action: { failure.resolve(goToSettings: { selectedTab = .settings }, retry: { await model.load() }) },
                actionTitle: failure.actionTitle,
                secondaryActionTitle: "输入 API 密钥…",
                secondaryAction: {
                    model.pendingSettingsAction = .bandwagonManual
                    selectedTab = .settings
                },
                onCopyDiagnostic: { model.copyDiagnosticSummary(for: "Bandwagon") }
            )
        } else if showsBandwagonSkeleton {
            OverviewLoadingSkeleton()
                .dashboardPanel(inset: layout.inset)
        } else {
            StatusCard(
                title: "正在同步套餐用量",
                message: "正在获取当前流量余量与节点运行状态…",
                icon: "antenna.radiowaves.left.and.right",
                tint: .secondary
            )
        }
    }

    // MARK: - 3X-UI 状态提示

    @ViewBuilder
    private var xuiSection: some View {
        if let xui = model.overview.xui, let error = xui.error {
            xuiFailure(xui: xui, error: error)
        }
    }

    private func xuiFailure(xui: XUIOverview, error: String) -> some View {
        let failure = ServiceFailure(service: "3X-UI", error: error, needsSettings: model.xuiNeedsSettings)
        return Group {
            if xui.clientCount != nil {
                StatusBanner(
                    title: failure.staleTitle,
                    message: failure.message,
                    icon: failure.icon,
                    tint: Theme.pillWarningText,
                    actionTitle: failure.actionTitle,
                    action: { failure.resolve(goToSettings: { selectedTab = .settings }, retry: { await model.load() }) },
                    secondaryActionTitle: "复制诊断",
                    secondaryAction: { model.copyDiagnosticSummary(for: "3X-UI") }
                )
            } else {
                StatusCard(
                    title: failure.title,
                    message: failure.message,
                    icon: failure.icon,
                    tint: Theme.pillWarningText,
                    action: { failure.resolve(goToSettings: { selectedTab = .settings }, retry: { await model.load() }) },
                    actionTitle: failure.actionTitle,
                    secondaryActionTitle: failure.goesToSettings ? nil : "前往设置",
                    secondaryAction: failure.goesToSettings ? nil : { selectedTab = .settings },
                    onCopyDiagnostic: { model.copyDiagnosticSummary(for: "3X-UI") }
                )
            }
        }
    }

    // MARK: - 流量与客户端

    @ViewBuilder
    private func activitySection(_ layout: DashboardLayout) -> some View {
        let history = model.recentDays
        let clients = Array((model.overview.xui?.clients ?? []).prefix(layout.rankLimit))
        if !history.isEmpty && !clients.isEmpty {
            HStack(alignment: .top, spacing: layout.gap) {
                traffic(history, layout: layout)
                topClientsCard(clients, layout: layout)
                    .frame(minHeight: layout.wide ? nil : 250, maxHeight: .infinity, alignment: .topLeading)
                    .dashboardPanel(inset: layout.inset)
                    .frame(width: layout.wide ? layout.rankingWidth : nil)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if !history.isEmpty {
            traffic(history, layout: layout)
        } else if !clients.isEmpty {
            topClientsCard(clients, layout: layout, standalone: true)
                .dashboardPanel(inset: layout.inset)
        }
    }

    private func traffic(_ days: [DailyBucket], layout: DashboardLayout) -> some View {
        MiniTrafficCard(buckets: days, onOpen: { selectedTab = .vps })
            .frame(minHeight: layout.wide ? min(510, layout.size.height * 0.42) : 250)
            .dashboardPanel(inset: layout.inset)
    }

    private func topClientsCard(_ clients: [Client], layout: DashboardLayout, standalone: Bool = false) -> some View {
        let peak = layout.wide ? clients.compactMap(\.used).max() ?? 0 : 0
        let barWidth = layout.rankingWidth * 0.28
        return VStack(alignment: .leading, spacing: 7) {
            PanelHeader(title: "用量排行") {
                if peak > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.chartDownload).frame(width: 7, height: 7)
                        Text("下载")
                        Circle().fill(Theme.chartUpload).frame(width: 7, height: 7)
                        Text("上传")
                    }
                    .font(Theme.label)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.trailing, 8)
                    .help("条形长度按本榜最高用量折算，悬停可查看下载和上传用量")
                }
                PanelLink(title: "全部客户端") {
                    model.resetClientList()
                    selectedTab = .clients
                }
            }

            if standalone && layout.wide && clients.count > 1 {
                let midpoint = (clients.count + 1) / 2
                HStack(alignment: .top, spacing: layout.gap) {
                    rankingRows(clients[..<midpoint], spacing: 6, peak: peak, barWidth: barWidth)
                    Divider()
                    rankingRows(clients[midpoint...], spacing: 6, peak: peak, barWidth: barWidth)
                }
            } else {
                rankingRows(clients[...], spacing: layout.wide ? 6 : 0, peak: peak, barWidth: barWidth)
            }
        }
    }

    private func rankingRows(_ clients: ArraySlice<Client>, spacing: CGFloat, peak: Int, barWidth: CGFloat) -> some View {
        VStack(spacing: spacing) {
            ForEach(Array(clients.enumerated()), id: \.element.id) { index, client in
                TopClientRow(rank: clients.startIndex + index + 1, client: client, peak: peak, barWidth: barWidth)
            }
        }
    }

    // MARK: - 服务器概况

    private func serverSummary(_ items: [SpecRow], layout: DashboardLayout) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelHeader(title: "服务器") {
                if let bwh = model.overview.bwh {
                    StatusPill(title: bwh.healthLabel, tone: bwh.healthTone)
                }
                PanelLink(title: "查看详情") { selectedTab = .vps }
            }
            if layout.wide, let server = model.overview.bwh, let host = server.hostname, !host.isEmpty {
                let info = [server.os, server.vmType?.uppercased(), server.node].compactMap { $0 }
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                VStack(alignment: .leading, spacing: 6) {
                    Label(host, systemImage: "server.rack")
                        .font(.title3.weight(.medium))
                        .lineLimit(1)
                        .help(host)
                    if !info.isEmpty {
                        Text(info)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(info)
                    }
                }
            }
            if layout.wide { Spacer(minLength: 0) }
            HStack(alignment: .top, spacing: 16) {
                ForEach(items) { item in
                    InfoCell(icon: item.icon, title: item.title, value: item.value, barFraction: item.fraction)
                }
            }
        }
        .dashboardPanel(inset: layout.inset)
    }

    private var specItems: [SpecRow] {
        var items: [SpecRow] = []
        let bwh = model.overview.bwh
        appendSpecRow(&items, icon: "globe", title: "位置", value: bwh?.location)
        if let ramLabel = usageLabel(total: bwh?.ramBytes, used: bwh?.ramUsedBytes) {
            items.append(SpecRow(
                icon: "memorychip",
                title: "内存",
                value: ramLabel,
                fraction: usageFraction(total: bwh?.ramBytes, used: bwh?.ramUsedBytes)
            ))
        }
        if let diskLabel = usageLabel(total: bwh?.diskBytes, used: bwh?.diskUsedBytes) {
            items.append(SpecRow(
                icon: "internaldrive",
                title: "磁盘",
                value: diskLabel,
                fraction: usageFraction(total: bwh?.diskBytes, used: bwh?.diskUsedBytes)
            ))
        }
        return items
    }
}

private struct TopClientRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let rank: Int
    let client: Client
    let peak: Int
    let barWidth: CGFloat

    @State private var copied = CopyFeedback()
    @State private var hovered = false
    @State private var copyHovered = false
    @FocusState private var copyFocused: Bool

    private var isSelected: Bool { model.inspectedClientID == client.id }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.inspectedClientID = isSelected ? nil : client.id
            } label: {
                HStack(spacing: 8) {
                    Text("\(rank)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 18, alignment: .trailing)

                    Text(client.name)
                        .font(.body)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .help(client.name)

                    Spacer(minLength: 0)

                    if peak > 0 {
                        trafficBar
                    }

                    statusIndicator
                        .frame(width: 42, alignment: .leading)

                    Text(ByteFormat.string(client.used))
                        .font(.body)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .frame(minWidth: 59, alignment: .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                let text = client.email ?? client.name
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied.show()
                model.showToast("已复制「\(client.name)」的邮箱")
            } label: {
                Image(systemName: copied.isVisible ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(copied.isVisible ? ClientState.online.textColor : Theme.secondaryText)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .frame(width: 28, height: 28)
                    .background(
                        copyHovered ? Theme.rowHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(copied.isVisible ? "已复制" : "复制邮箱")
            .accessibilityLabel(copied.isVisible ? "已复制 \(client.name) 的邮箱" : "复制 \(client.name) 的邮箱")
            .focused($copyFocused)
            .onHover { copyHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: copyHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: copied.isVisible)
            .opacity(hovered || copied.isVisible || copyFocused ? 1 : 0)
        }
        .padding(.horizontal, 6)
        .frame(height: Theme.overviewClientRowHeight)
        .background(isSelected ? Theme.sidebarSelection : (hovered ? Theme.rowHover : Color.clear), in: .rect(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 20)
                    .padding(.leading, 6)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            hovered = hovering
        }
        .contextMenu {
            Button(isSelected ? "收起详情面板" : "打开详情面板") {
                model.inspectedClientID = isSelected ? nil : client.id
            }
            if client.subId?.isEmpty == false {
                Divider()
                Button("复制通用订阅链接") {
                    Task { await model.copyClientSubscription(client, format: .standard) }
                }
                Button("复制 Clash 订阅链接") {
                    Task { await model.copyClientSubscription(client, format: .clash) }
                }
            }
            Divider()
            Button("复制邮箱") {
                let text = client.email ?? client.name
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                model.showToast("已复制「\(client.name)」的邮箱")
            }
        }
    }

    private var statusIndicator: some View {
        ClientStatusLabel(client: client, onlineUnknown: model.overview.xui?.onlineUnknown == true)
    }

    /// Both columns of a standalone ranking share a scale. No track: the
    /// lengths compare traffic between clients, they don't represent caps.
    private var trafficBar: some View {
        let transfer = "下载 \(ByteFormat.string(client.down))，上传 \(ByteFormat.string(client.up))"
        let scale = barWidth / CGFloat(peak)
        return HStack(spacing: 0) {
            if let down = client.down, let up = client.up {
                Theme.chartDownload.frame(width: CGFloat(max(0, down)) * scale)
                Theme.chartUpload.frame(width: CGFloat(max(0, up)) * scale)
            }
        }
        .frame(height: 7)
        .clipShape(Capsule())
        .frame(width: barWidth, height: 26, alignment: .leading)
        .padding(.trailing, 8)
        .contentShape(Rectangle())
        .help(transfer)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(transfer)
    }
}
