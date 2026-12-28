import AppKit
import SwiftUI

extension AppModel {
    var clientList: ClientList {
        ClientList(
            filter: ClientFilter(rawValue: clientListFilter) ?? .all,
            query: clientListQuery,
            sort: ClientSort(ClientSort.Column(rawValue: clientListSort) ?? .usage, ascending: clientListSortAscending)
        )
    }
}

private extension TableColumn {
    func columnSize(_ hint: ClientColumnShare.Column) -> Self {
        width(min: hint.minimum, ideal: hint.ideal, max: hint.maximum)
    }
}

struct ClientsView: View {
    @Environment(AppModel.self) private var model
    @Binding var selectedTab: ContentView.Tab
    @FocusState private var searchFocused: Bool
    @FocusState private var tableFocused: Bool
    @State private var selection: Client.ID?

    private var sortOrder: Binding<[ClientSort]> {
        Binding {
            [model.clientList.sort]
        } set: { newOrder in
            guard let first = newOrder.first else { return }
            model.clientListSort = first.column.rawValue
            model.clientListSortAscending = first.order == .forward
        }
    }

    private var filter: Binding<ClientFilter> {
        Binding(get: { model.clientList.filter }, set: { model.clientListFilter = $0.rawValue })
    }

    var body: some View {
        @Bindable var model = model
        Group {
            if let clients = model.overview.xui?.clients, !clients.isEmpty, model.overview.xui?.error == nil {
                browser(clients)
            } else {
                emptyState
            }
        }
        .searchable(text: $model.clientListQuery, placement: .toolbar, prompt: "搜索客户端")
        .searchFocused($searchFocused)
        .onChange(of: searchFocused) { _, focused in model.searchFieldFocused = focused }
        .onDisappear { model.searchFieldFocused = false }
        .onChange(of: model.focusClientSearchCount, initial: true) { _, request in
            guard request > 0 else { return }
            model.focusClientSearchCount = 0
            Task { @MainActor in
                await Task.yield()
                searchFocused = true
            }
        }
        .onChange(of: model.showQuickSwitcher) { _, showing in
            if !showing && !searchFocused { tableFocused = true }
        }
        .onChange(of: model.inspectedClientID) { _, id in
            if let id { selection = id }
        }
    }

    private func browser(_ clients: [Client]) -> some View {
        let rows = model.clientList.visible(in: clients)
        return GeometryReader { geometry in
            let layout = DashboardLayout(size: geometry.size)
            HStack(alignment: .top, spacing: layout.gap) {
                clientList(rows, showsTotal: !layout.wide)
                    .clipShape(.rect(cornerRadius: Theme.dashboardRadius))
                    .dashboardPanel(inset: 0)
                    .frame(width: layout.clientTableWidth)
                if layout.wide {
                    ClientSummary(
                        layout: layout,
                        rows: rows,
                        selected: rows.first { $0.id == selection },
                        onlineUnknown: model.overview.xui?.onlineUnknown == true,
                        open: { model.inspectedClientID = $0 },
                        clearSelection: { selection = nil }
                    )
                    .frame(width: layout.summaryWidth)
                }
            }
            .padding(.vertical, layout.gap)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: rows.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
    }

    private func clientList(_ rows: [Client], showsTotal: Bool) -> some View {
        let hasFilter = model.clientList.filter != .all || !model.clientListQuery.isEmpty
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("筛选客户端", selection: filter) {
                    ForEach(ClientFilter.allCases, id: \.self) { item in
                        Text(item.title(onlineUnknown: model.overview.xui?.onlineUnknown == true)).tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()

                if hasFilter {
                    Button("清除筛选") { clearFilter() }
                        .buttonStyle(.link)
                }

                Spacer(minLength: 8)
                if showsTotal {
                    Text("\(rows.count) 项，共 \(ByteFormat.string(ClientList.totalUsage(rows)))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Button("显示详情", systemImage: "info.circle") {
                    model.inspectedClientID = selection
                }
                .disabled(selection == nil)
                .labelStyle(.iconOnly)
                .buttonBorderShape(.circle)
                .keyboardShortcut("i", modifiers: .command)
                .help("显示所选客户端的详情 (⌘I)")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            // Keep one table and its column headers in place through an empty filter.
            clientTable(rows)
                .scrollContentBackground(.hidden)
                .overlay {
                    if rows.isEmpty {
                        emptyFilter
                            .fixedSize()
                    }
                }
        }
    }

    private var emptyFilter: some View {
        let searching = !model.clientListQuery.isEmpty
        let filter = model.clientList.filter
        let label: (String, String) = switch (searching, filter) {
        case (false, .off): ("没有已停用的客户端", "pause.circle")
        case (false, .warn): ("没有需要预警的客户端", "exclamationmark.triangle")
        case (false, .online): (model.overview.xui?.onlineUnknown == true ? "暂无最近活跃的客户端" : "暂无在线客户端", "dot.radiowaves.left.and.right")
        default: ("没有匹配的客户端", "magnifyingglass")
        }
        return ContentUnavailableView {
            Label(label.0, systemImage: label.1)
        } actions: {
            Button("查看全部客户端", action: clearFilter)
        }
    }

    private func clearFilter() {
        model.clientListFilter = ClientFilter.all.rawValue
        model.clientListQuery = ""
    }

    private func clientTable(_ rows: [Client]) -> some View {
        let unknown = model.overview.xui?.onlineUnknown == true
        return Table(rows, selection: $selection, sortOrder: sortOrder) {
            TableColumn("状态") { client in
                ClientStatusLabel(client: client, onlineUnknown: unknown)
            }
            .columnSize(ClientColumnShare.status)
            TableColumn("客户端", sortUsing: ClientSort(.name)) { client in
                VStack(alignment: .leading, spacing: 2) {
                    Text(client.name).lineLimit(1)
                    if let email = client.email, !email.isEmpty, email != client.name {
                        Text(email)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(minHeight: 42)
                .help(client.name)
            }
            .columnSize(ClientColumnShare.name)
            TableColumn("上次在线", sortUsing: ClientSort(.recent)) { client in
                let activity = client.activityRecord(onlineUnknown: unknown)
                Text(activity.lastOnlineRelativeText())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .monospacedDigit()
                    .help("上次在线 \(activity.lastOnlineText())")
                    .accessibilityLabel("上次在线 \(activity.lastOnlineText())")
            }
            .columnSize(ClientColumnShare.lastOnline)
            TableColumn("用量", sortUsing: ClientSort(.usage)) { client in
                Text(ByteFormat.string(client.used))
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityLabel("已用 \(ByteFormat.string(client.used))")
            }
            .columnSize(ClientColumnShare.usage)
            TableColumn("配额", sortUsing: ClientSort(.quota)) { client in
                ClientQuotaCell(client: client)
            }
            .columnSize(ClientColumnShare.quota)
            TableColumn("") { client in
                Button { copyEmail(client) } label: {
                    Image(systemName: "doc.on.doc")
                        .frame(width: ClientColumnShare.copy.minimum, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("复制邮箱")
                .accessibilityLabel("复制 \(client.name) 的邮箱")
            }
            .columnSize(ClientColumnShare.copy)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .focused($tableFocused)
        .onKeyPress(.return) {
            guard let selection else { return .ignored }
            model.inspectedClientID = selection
            return .handled
        }
        .contextMenu(forSelectionType: Client.ID.self) { ids in
            if let id = ids.first, let client = rows.first(where: { $0.id == id }) {
                Button("显示详情") { model.inspectedClientID = id }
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
                Button("复制邮箱") { copyEmail(client) }
            }
        } primaryAction: { ids in
            if let id = ids.first { model.inspectedClientID = id }
        }
    }

    private func copyEmail(_ client: Client) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(client.email ?? client.name, forType: .string)
        model.showToast("已复制「\(client.name)」的邮箱")
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.overview.xui == nil && model.xuiLoading {
            ProgressView("正在加载客户端…")
        } else if let error = model.overview.xui?.error {
            let failure = ServiceFailure(service: "3X-UI", error: error, needsSettings: model.xuiNeedsSettings)
            StatusCard(
                title: failure.title,
                message: failure.message,
                icon: failure.icon,
                tint: Theme.pillWarningText,
                action: { failure.resolve(goToSettings: { selectedTab = .settings }, retry: { await model.load() }) },
                actionTitle: failure.actionTitle,
                secondaryActionTitle: failure.goesToSettings ? nil : "前往设置",
                secondaryAction: failure.goesToSettings ? nil : {
                    model.pendingSettingsAction = .xui
                    selectedTab = .settings
                },
                onCopyDiagnostic: { model.copyDiagnosticSummary(for: "3X-UI") }
            )
            .padding(.horizontal, Theme.pagePadding)
        } else if !model.settings.xuiReady, let keychainWarning = model.credentialAccessWarning {
            StatusCard(
                title: "钥匙串凭据访问受限",
                message: keychainWarning,
                icon: "key.slash",
                tint: Theme.pillWarningText,
                action: { Task { await model.retryCredentialRestore() } },
                actionTitle: "重新读取",
                secondaryActionTitle: "前往设置",
                secondaryAction: {
                    model.pendingSettingsAction = .xui
                    selectedTab = .settings
                },
                onCopyDiagnostic: { model.copyDiagnosticSummary(for: "Keychain") }
            )
            .padding(.horizontal, Theme.pagePadding)
        } else {
            StatusCard(
                title: model.settings.xuiReady ? "暂无客户端" : "连接 3X-UI",
                message: model.settings.xuiReady ? "面板中还没有客户端。" : "连接面板后即可查看在线状态、用量和订阅链接。",
                icon: "person.2",
                tint: .secondary,
                action: {
                    model.pendingSettingsAction = .xui
                    selectedTab = .settings
                },
                actionTitle: "前往设置"
            )
            .padding(.horizontal, Theme.pagePadding)
        }
    }
}

private struct ClientQuotaCell: View {
    let client: Client

    var body: some View {
        if let total = client.total, total > 0 {
            VStack(alignment: .leading, spacing: 4) {
                Text(ByteFormat.string(total)).monospacedDigit().lineLimit(1)
                UsageBar(value: client.quotaFraction, tint: client.quotaTint, height: 3)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("配额 \(ByteFormat.string(total))，已用 \(ByteFormat.percent(client.quotaFraction * 100))")
        } else {
            Text("不限").foregroundStyle(.secondary)
        }
    }
}
