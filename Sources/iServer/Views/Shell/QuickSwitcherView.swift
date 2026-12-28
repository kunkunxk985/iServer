import AppKit
import SwiftUI

/// Spotlight-style ⌘K command palette: jump to any client, filter view, or page,
/// or copy a client's subscription link in one keystroke without leaving your place.
struct QuickSwitcherView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selectedTab: ContentView.Tab

    @State private var query = ""
    @State private var selectedID: Entry.ID?
    @State private var copiedID: String?
    @FocusState private var fieldFocused: Bool

    private enum Entry: Identifiable {
        case client(Client)
        case command(id: String, title: String, subtitle: String, icon: String, shortcut: String?, run: () -> Void)

        var id: String {
            switch self {
            case .client(let client): "client:\(client.id)"
            case .command(let id, _, _, _, _, _): "cmd:\(id)"
            }
        }

        var isCommand: Bool {
            if case .command = self { return true }
            return false
        }
    }

    private var onlineUnknown: Bool { model.overview.xui?.onlineUnknown == true }

    private func showClients(_ filter: ClientFilter) {
        model.resetClientList(to: filter)
        selectedTab = .clients
    }

    private var entries: [Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let commands: [Entry] = [
            .command(id: "overview", title: "前往总览", subtitle: "查看套餐余量和用量排行", icon: "square.grid.2x2", shortcut: "⌘1") {
                selectedTab = .overview
            },
            .command(id: "vps", title: "前往服务器", subtitle: "查看流量历史趋势与机器规格", icon: "server.rack", shortcut: "⌘2") {
                selectedTab = .vps
            },
            .command(id: "clients-all", title: "前往客户端（全部）", subtitle: "浏览与排序所有客户端", icon: "person.2", shortcut: "⌘3") {
                showClients(.all)
            },
            .command(id: "clients-online", title: "筛选\(ClientFilter.online.title(onlineUnknown: onlineUnknown))客户端",
                     subtitle: onlineUnknown ? "在线状态未知，根据最近活动时间筛选" : "只看当前正在连接的客户端",
                     icon: onlineUnknown ? "clock" : "dot.radiowaves.left.and.right", shortcut: nil) {
                showClients(.online)
            },
            .command(id: "clients-warn", title: "筛选预警客户端", subtitle: "查看接近配额上限或即将过期的客户端", icon: "exclamationmark.triangle", shortcut: nil) {
                showClients(.warn)
            },
            .command(id: "clients-off", title: "筛选已停用客户端", subtitle: "查看已停用或已过期的客户端", icon: "pause.circle", shortcut: nil) {
                showClients(.off)
            },
            .command(id: "refresh", title: "立即刷新数据", subtitle: "更新服务器和客户端数据", icon: "arrow.clockwise", shortcut: "⌘R") {
                Task { await model.load() }
            },
            .command(id: "settings", title: "前往设置", subtitle: "管理连接、刷新频率和外观", icon: "gearshape", shortcut: "⌘,") {
                selectedTab = .settings
            },
        ]

        let allClients = model.overview.xui?.clients ?? []
        if q.isEmpty {
            let prioritized = allClients
                .sorted { lhs, rhs in
                    let lw = (lhs.isWarned ? 2 : 0) + (lhs.isConnected ? 1 : 0)
                    let rw = (rhs.isWarned ? 2 : 0) + (rhs.isConnected ? 1 : 0)
                    if lw != rw { return lw > rw }
                    return (lhs.used ?? 0) > (rhs.used ?? 0)
                }
                .prefix(6)
                .map(Entry.client)
            return prioritized + commands
        }

        let matchedClients = allClients.lazy.filter { client in
            client.matchesSearch(q) ||
            client.statusTitle(onlineUnknown: onlineUnknown).localizedCaseInsensitiveContains(q)
        }
        .prefix(10)
        .map(Entry.client)

        let matchedCommands = commands.filter { entry in
            guard case let .command(_, title, subtitle, _, _, _) = entry else { return false }
            return title.localizedCaseInsensitiveContains(q) || subtitle.localizedCaseInsensitiveContains(q)
        }

        // An explicit scope should open that list, even with many matching rows.
        if ClientFilter(rawValue: q) != nil || q == "已停用" || q == "最近活跃" {
            return matchedCommands + matchedClients
        }
        return Array(matchedClients) + matchedCommands
    }

    var body: some View {
        let items = entries
        let index = items.firstIndex { $0.id == selectedID } ?? 0
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                searchBar
                Divider()
                resultsList(items, selected: index)
                Divider()
                footerHints
            }
            .onChange(of: query) { _, _ in
                selectedID = nil
                if let first = items.first { proxy.scrollTo(first.id, anchor: .top) }
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard !items.isEmpty else { return .handled }
                let delta = press.key == .upArrow ? -1 : 1
                let next = items[(index + delta + items.count) % items.count]
                selectedID = next.id
                proxy.scrollTo(next.id)
                return .handled
            }
            .onKeyPress(.return) {
                if !items.isEmpty { activate(items[index]) }
                return .handled
            }
        }
        .frame(width: Theme.quickSwitcherWidth)
        .onAppear {
            selectedID = nil
            fieldFocused = true
            Task { @MainActor in
                fieldFocused = true
            }
        }
        .onChange(of: fieldFocused) { _, focused in
            model.quickSwitcherFocused = focused
        }
        .onDisappear {
            model.quickSwitcherFocused = false
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            TextField("搜索客户端、状态或页面…", text: $query)
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .font(Theme.ui(14))
                .focused($fieldFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                    fieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("清空关键词")
            }
            Text("ESC")
                .font(Theme.figure(11, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Theme.fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }

    @ViewBuilder
    private func resultsList(_ items: [Entry], selected: Int) -> some View {
        if items.isEmpty {
            VStack(spacing: 6) {
                Text("没有找到匹配项")
                    .font(Theme.ui(13, weight: .medium))
                Text("试试客户端名称、邮箱、协议或页面名")
                    .font(Theme.label)
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0, item.isCommand != items[index - 1].isCommand {
                            Divider().padding(.horizontal, 8).padding(.vertical, 4)
                        }
                        row(for: item, active: index == selected)
                            .id(item.id)
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 340)
        }
    }

    private func row(for item: Entry, active: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                activate(item)
            } label: {
                HStack(spacing: 10) {
                    switch item {
                    case .client(let client):
                        ClientStatusLabel(client: client, onlineUnknown: onlineUnknown)
                            .frame(width: 44, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(client.name)
                                .font(Theme.ui(13, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let sub = clientSubtitle(client) {
                                Text(sub)
                                    .font(Theme.ui(11.5))
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(ByteFormat.string(client.used))
                            .font(Theme.figure(12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondaryText)
                    case let .command(_, title, subtitle, icon, shortcut, _):
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active ? Color.primary : Theme.secondaryText)
                            .frame(width: 26, height: 26)
                            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title)
                                .font(Theme.ui(13, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(subtitle)
                                .font(Theme.ui(11.5))
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if let shortcut {
                            Text(shortcut)
                                .font(Theme.figure(11.5, weight: .medium))
                                .foregroundStyle(Theme.tertiaryText)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityAddTraits(active ? .isSelected : [])

            if case .client(let client) = item, client.subId?.isEmpty == false {
                let isCopied = copiedID == client.id
                Button {
                    Task {
                        if await model.copyClientSubscription(client, format: .standard) {
                            copiedID = client.id
                            try? await Task.sleep(for: .seconds(1.2))
                            if copiedID == client.id { copiedID = nil }
                        }
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "link")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isCopied ? Theme.pillSuccessText : Theme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(Theme.subtleButtonFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("复制 \(client.name) 的订阅链接")
                .accessibilityLabel("复制 \(client.name) 的订阅链接")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .modifier(RowHighlight(selected: active))
    }

    private var footerHints: some View {
        HStack(spacing: 14) {
            hint(key: "↑↓", text: "选择")
            hint(key: "↵", text: "打开")
            hint(key: "⌘F", text: "客户端筛选")
            Spacer(minLength: 8)
            if let total = model.overview.xui?.clients?.count, total > 0 {
                Text("共 \(total) 个客户端")
                    .font(Theme.label)
                    .foregroundStyle(Theme.tertiaryText)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func hint(key: String, text: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(Theme.figure(11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Theme.fill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(text)
                .font(Theme.label)
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    private func clientSubtitle(_ client: Client) -> String? {
        var parts: [String] = []
        if let email = client.email, !email.isEmpty, email != client.name { parts.append(email) }
        if let inbound = client.inbound, !inbound.isEmpty { parts.append(inbound) }
        if let warning = client.expiryWarning { parts.append(warning) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func activate(_ item: Entry) {
        switch item {
        case .client(let client):
            model.inspectedClientID = client.id
            dismiss()
        case .command(_, _, _, _, _, let run):
            run()
            dismiss()
        }
    }

    private func dismiss() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
            model.showQuickSwitcher = false
        }
    }
}
