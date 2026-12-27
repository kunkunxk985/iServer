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
            let compact = geometry.size.height < 685
            let limit = compact ? 6 : (geometry.size.height >= 820 ? 10 : 8)
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 16 : 20) {
                    bwhSection
                    xuiSection
                    if model.overview.bwhHistory?.isEmpty == false || model.overview.xui?.clients?.isEmpty == false {
                        Divider()
                        activitySection(limit: limit)
                    }
                    serverSummarySection
                }
                .frame(maxWidth: 1160, alignment: .leading)
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 14)
                .padding(.bottom, 24)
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
    private var bwhSection: some View {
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
                    title: "连接搬瓦工",
                    message: "登录搬瓦工账号或填写 API 密钥，即可查看套餐用量和服务器状态。",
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
                if let error = bwh?.error {
                    BandwagonFailureBanner(error: error, selectedTab: $selectedTab)
                }
                QuotaSummary()
            }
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
    private func activitySection(limit: Int) -> some View {
        let history = model.overview.bwhHistory ?? []
        let clients = Array((model.overview.xui?.clients ?? []).prefix(limit))
        if !history.isEmpty && !clients.isEmpty {
            HStack(alignment: .top, spacing: 24) {
                MiniTrafficCard(points: history, onOpen: { selectedTab = .vps })
                    .frame(maxWidth: .infinity)
                Divider()
                topClientsCard(clients)
                    .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if !history.isEmpty {
            MiniTrafficCard(points: history, onOpen: { selectedTab = .vps })
        } else if !clients.isEmpty {
            topClientsCard(clients)
        }
    }

    private func topClientsCard(_ clients: [Client]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            PanelHeader(title: "用量排行") {
                PanelLink(title: "全部客户端") {
                    model.clientListFilter = "全部"
                    selectedTab = .clients
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(clients.enumerated()), id: \.element.id) { index, client in
                    TopClientRow(rank: index + 1, client: client)
                }
            }
        }
    }

    // MARK: - 服务器概况

    @ViewBuilder
    private var serverSummarySection: some View {
        let items = specItems
        if !items.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                PanelHeader(title: "服务器") {
                    if let bwh = model.overview.bwh {
                        StatusPill(title: bwh.healthLabel, tone: bwh.healthTone)
                    }
                    PanelLink(title: "查看详情") { selectedTab = .vps }
                }
                HStack(alignment: .top, spacing: 24) {
                    ForEach(items) { item in
                        InfoCell(icon: item.icon, title: item.title, value: item.value, barFraction: item.fraction)
                    }
                }
            }
        }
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

    @State private var copied = false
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
                copied = true
                model.showToast("已复制「\(client.name)」的邮箱")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(copied ? ClientState.online.swiftColor : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28)
                    .background(
                        copyHovered ? Theme.rowHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(copied ? "已复制" : "复制邮箱")
            .accessibilityLabel(copied ? "已复制 \(client.name) 的邮箱" : "复制 \(client.name) 的邮箱")
            .focused($copyFocused)
            .onHover { copyHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: copyHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: copied)
            .opacity(hovered || copied || copyFocused ? 1 : 0)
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
}
