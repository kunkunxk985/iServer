import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @AppStorage("BandwagonSidebarExpanded") private var isSidebarExpanded = true
    @State private var tab: Tab = .overview

    enum Tab: String, Hashable, CaseIterable, Identifiable {
        case overview, vps, clients, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: "总览"
            case .vps: "服务器"
            case .clients: "客户端"
            case .settings: "设置"
            }
        }

        var icon: String {
            switch self {
            case .overview: "square.grid.2x2"
            case .vps: "server.rack"
            case .clients: "person.2"
            case .settings: "gearshape"
            }
        }
    }

    /// A single selection drives both the sidebar and the client's filter control.
    /// Jumping from a menu item, ⌘K or the status item updates the same selection.
    private enum Destination: Hashable {
        case overview, vps, clients(ClientFilter), settings
    }

    private var selection: Binding<Destination?> {
        Binding {
            switch tab {
            case .overview: .overview
            case .vps: .vps
            case .clients: .clients(ClientFilter(rawValue: model.clientListFilter) ?? .all)
            case .settings: .settings
            }
        } set: { newValue in
            switch newValue {
            case .overview: tab = .overview
            case .vps: tab = .vps
            case .clients(let filter):
                model.resetClientList(to: filter)
                tab = .clients
            case .settings: tab = .settings
            case nil: break
            }
        }
    }

    private var visibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { isSidebarExpanded ? .all : .detailOnly },
            set: { isSidebarExpanded = $0 != .detailOnly }
        )
    }

    private var showingClient: Binding<Bool> {
        Binding(
            get: { model.inspectedClientID != nil },
            set: { if !$0 { model.inspectedClientID = nil } }
        )
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: visibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 168, ideal: 206, max: 294)
        } detail: {
            activePage
                .frame(minWidth: 660, maxWidth: .infinity, maxHeight: .infinity)
                // Keep scrolled content below the native title bar. Its buttons
                // retain their system material without a rectangular backdrop.
                .clipped()
                .background(tab == .settings || scheme == .dark ? Theme.canvas : Theme.underPage)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .navigationTitle(tab.title)
                .navigationSubtitle(subtitle)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        ServiceStatusButton { tab = $0 }
                        Button {
                            Task { await model.load() }
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                                .symbolEffect(.rotate, options: .repeating, isActive: model.loading && !reduceMotion)
                        }
                        .disabled(model.loading)
                        .help("刷新 (⌘R)")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { model.showQuickSwitcher.toggle() } label: {
                            Label("快速跳转", systemImage: "command")
                        }
                        .help("快速跳转 (⌘K)")
                        .popover(isPresented: $model.showQuickSwitcher, arrowEdge: .bottom) {
                            QuickSwitcherView(selectedTab: $tab)
                        }
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.toastMessage)
        .focusedSceneValue(\.selectedTab, $tab)
        .sheet(isPresented: showingClient) {
            if let id = model.inspectedClientID {
                ClientDetailSheet(clientID: id, followsClientList: tab == .clients)
                    .frame(width: Theme.detailSheetWidth)
                    .overlay(alignment: .bottom) { toast }
            }
        }
        .overlay(alignment: .bottom) {
            if model.inspectedClientID == nil { toast }
        }
        .onChange(of: model.requestedTabRawValue, initial: true) { _, raw in
            guard let raw, let target = Tab(rawValue: raw) else { return }
            if target == .clients { model.resetClientList() }
            tab = target
            model.requestedTabRawValue = nil
        }
        .task {
            if DevSnapshot.directory != nil {
                await DevSnapshot.run(model: model) { tab = $0 }
            }
        }
    }

    @ViewBuilder private var toast: some View {
        if let message = model.toastMessage {
            Text(message)
                .font(.callout)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 18)
                .allowsHitTesting(false)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var subtitle: String {
        guard tab != .settings else { return "" }
        if model.error != nil && tab == .overview { return "部分数据未更新" }
        if tab == .clients, let xui = model.overview.xui, let total = xui.clientCount {
            if xui.onlineUnknown == true { return "\(total) 个客户端 · 在线状态未知" }
            if let online = xui.onlineCount { return "\(total) 个客户端 · \(online) 个在线" }
        }
        if tab == .vps, let host = model.overview.bwh?.hostname, !host.isEmpty {
            return host
        }
        if model.loading { return "正在同步…" }
        if model.error != nil { return "部分数据未更新" }
        guard let timestamp = model.overview.fetchedAt else { return "" }
        let time = DateFormats.string("HH:mm", Date(timeIntervalSince1970: timestamp))
        return "上次更新 \(time)"
    }

    private var sidebar: some View {
        let clients = model.overview.xui?.clients
        return List(selection: selection) {
            Section("iServer") {
                Label(Tab.overview.title, systemImage: Tab.overview.icon)
                    .tag(Destination.overview)
                Label(Tab.vps.title, systemImage: Tab.vps.icon)
                    .tag(Destination.vps)
            }

            Section("客户端") {
                Label("全部客户端", systemImage: Tab.clients.icon)
                    .badge(clients?.count ?? 0)
                    .tag(Destination.clients(.all))
                if let clients, !clients.isEmpty {
                    let unknown = model.overview.xui?.onlineUnknown == true
                    Label(ClientFilter.online.title(onlineUnknown: unknown), systemImage: unknown ? "clock" : "dot.radiowaves.left.and.right")
                        .badge(clients.filter(\.isConnected).count)
                        .help(unknown ? "在线状态未知，根据最近活动时间筛选" : "显示在线客户端")
                        .tag(Destination.clients(.online))
                    Label("预警", systemImage: "exclamationmark.triangle")
                        .badge(clients.filter(\.isWarned).count)
                        .tag(Destination.clients(.warn))
                    Label("已停用", systemImage: "pause.circle")
                        .badge(clients.filter(\.isDeactivated).count)
                        .tag(Destination.clients(.off))
                }
            }

            Section {
                Label(Tab.settings.title, systemImage: Tab.settings.icon)
                    .tag(Destination.settings)
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var activePage: some View {
        switch tab {
        case .overview:
            OverviewView(selectedTab: $tab)
        case .vps:
            VPSView(selectedTab: $tab)
        case .clients:
            ClientsView(selectedTab: $tab)
        case .settings:
            SettingsView()
        }
    }

    static func shortAgeLabel(_ timestamp: Double, now: Date) -> String {
        let date = Date(timeIntervalSince1970: timestamp)
        let age = now.timeIntervalSince(date)
        if age < 60 { return "刚刚" }
        if age < 3600 { return "\(Int(age / 60)) 分钟前" }
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return DateFormats.string("HH:mm", date)
        }
        return DateFormats.string("M/d HH:mm", date)
    }

    static func updatedLabel(_ timestamp: Double, now: Date) -> String {
        let label = shortAgeLabel(timestamp, now: now)
        return now.timeIntervalSince1970 - timestamp < 3600 ? "\(label)更新" : "更新于 \(label)"
    }
}
