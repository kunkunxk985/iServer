import AppKit
import SwiftUI

struct VPSView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selectedTab: ContentView.Tab
    @State private var copiedSpecID: String?
    @State private var hoveredSpecID: String?
    @State private var showQuota = false
    @State private var range: TrafficRange = .week

    init(selectedTab: Binding<ContentView.Tab>) {
        _selectedTab = selectedTab
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = DashboardLayout(size: geometry.size)
            ScrollView {
                pageContent(layout)
                    .frame(maxWidth: layout.width, alignment: .leading)
                    .padding(.vertical, layout.gap)
                    .modifier(CenterWhenShort(enabled: bwh?.usedBytes == nil && !showsLoadingSkeleton, reserving: 40))
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var showsLoadingSkeleton: Bool {
        model.settings.bwhReady &&
        model.bwhLoading &&
        bwh?.usedBytes == nil &&
        bwh?.error == nil
    }

    private func pageContent(_ layout: DashboardLayout) -> some View {
        VStack(alignment: .leading, spacing: layout.gap) {
            if !model.settings.bwhReady {
                if let keychainWarning = model.credentialAccessWarning {
                    StatusCard(
                        title: "钥匙串凭据访问受限",
                        message: keychainWarning,
                        icon: "key.slash",
                        tint: Theme.pillWarningText,
                        action: { Task { await model.retryCredentialRestore() } },
                        actionTitle: "重新读取",
                        secondaryActionTitle: "手动输入 API",
                        secondaryAction: {
                            model.pendingSettingsAction = .bandwagonManual
                            selectedTab = .settings
                        },
                        onCopyDiagnostic: { model.copyDiagnosticSummary(for: "Keychain") }
                    )
                } else {
                    StatusCard(
                        title: "尚未连接 Bandwagon",
                        message: "可登录 Bandwagon 账号，或手动填写 VEID 和 API Key。",
                        icon: "server.rack",
                        tint: .secondary,
                        action: {
                            model.pendingSettingsAction = .bandwagonLogin
                            selectedTab = .settings
                        },
                        actionTitle: "前往绑定",
                        secondaryActionTitle: "手动输入 API",
                        secondaryAction: {
                            model.pendingSettingsAction = .bandwagonManual
                            selectedTab = .settings
                        }
                    )
                }
            } else if bwh?.usedBytes != nil {
                if let error = bwh?.error {
                    BandwagonFailureBanner(error: error, selectedTab: $selectedTab)
                }
                loadedSections(layout)
            } else if let error = bwh?.error {
                let failure = ServiceFailure(service: "Bandwagon", error: error, needsSettings: model.bwhNeedsSettings)
                StatusCard(
                    title: failure.title,
                    message: failure.message,
                    icon: failure.icon,
                    tint: Theme.pillWarningText,
                    action: { failure.resolve(goToSettings: { selectedTab = .settings }, retry: { await model.load() }) },
                    actionTitle: failure.actionTitle,
                    secondaryActionTitle: "手动输入 API",
                    secondaryAction: {
                        model.pendingSettingsAction = .bandwagonManual
                        selectedTab = .settings
                    },
                    onCopyDiagnostic: { model.copyDiagnosticSummary(for: "Bandwagon") }
                )
            } else if showsLoadingSkeleton {
                VPSLoadingSkeleton()
                    .dashboardPanel(inset: layout.inset)
            } else {
                StatusCard(
                    title: "正在同步服务器信息",
                    message: "正在获取套餐、规格与流量趋势…",
                    icon: "antenna.radiowaves.left.and.right",
                    tint: .secondary
                )
            }
        }
    }

    @ViewBuilder
    private func loadedSections(_ layout: DashboardLayout) -> some View {
        let points = model.overview.bwhHistory ?? []
        if layout.wide && !points.isEmpty {
            HStack(alignment: .top, spacing: layout.gap) {
                TrafficHistoryChart(points: points, range: $range, wide: true)
                    .dashboardPanel(inset: layout.inset)
                VStack(alignment: .leading, spacing: layout.gap) {
                    systemCard(inColumn: true, rowPadding: layout.specRowPadding)
                        .dashboardPanel(inset: layout.inset)
                    VStack(alignment: .leading, spacing: 20) {
                        PanelHeader(title: "套餐用量")
                        QuotaSummary(stacked: true)
                    }
                    .dashboardPanel(inset: layout.inset)
                }
                .frame(width: layout.summaryWidth)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            systemCard(inColumn: false, rowPadding: 7)
                .dashboardPanel(inset: layout.inset)
            if points.isEmpty {
                QuotaSummary()
                    .dashboardPanel(inset: layout.inset)
            } else {
                TrafficHistoryChart(points: points, range: $range, wide: false)
                    .dashboardPanel(inset: layout.inset)
                quotaDisclosure
                    .dashboardPanel(inset: layout.inset)
            }
        }
    }

    private var quotaDisclosure: some View {
        DisclosureGroup(isExpanded: $showQuota) {
            QuotaSummary()
                .padding(.top, 10)
        } label: {
            HStack(spacing: 12) {
                Text("套餐用量").font(.headline)
                if !showQuota {
                    Text("已用 \(ByteFormat.string(bwh?.usedBytes))，共 \(ByteFormat.string(bwh?.quotaBytes))")
                    if let reset = ByteFormat.resetDate(bwh?.resetAt) {
                        Text("\(reset)重置")
                    }
                }
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - 系统概况

    private func systemCard(inColumn: Bool, rowPadding: CGFloat) -> some View {
        let items = specItems
        let columns = inColumn ? 2 : (items.count > 6 ? 4 : 3)
        let rows = stride(from: 0, to: items.count, by: columns).map { start in
            Array(items[start..<min(start + columns, items.count)])
        }
        return VStack(alignment: .leading, spacing: 4) {
            PanelHeader(title: "系统概况") {
                if let bwh {
                    StatusPill(title: bwh.healthLabel, tone: bwh.healthTone)
                }
            }
            .padding(.bottom, 3)

            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 {
                    CardDivider()
                }
                HStack(alignment: .top, spacing: 20) {
                    ForEach(row) { item in
                        specCell(item)
                    }
                    ForEach(0..<(columns - row.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, rowPadding)
            }
        }
    }

    private func specCell(_ item: SpecRow) -> some View {
        let copyable = item.fraction == nil
        let isHovered = hoveredSpecID == item.id
        let isCopied = copiedSpecID == item.id
        return ZStack(alignment: .topTrailing) {
            InfoCell(icon: item.icon, title: item.title, value: item.value, barFraction: item.fraction)
            if copyable {
                Button {
                    copySpec(item)
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isCopied ? ClientState.online.swiftColor : Theme.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .opacity(isHovered || isCopied ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
                .help("复制\(item.title)")
                .accessibilityLabel("复制\(item.title)")
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredSpecID = item.id
            } else if hoveredSpecID == item.id {
                hoveredSpecID = nil
            }
        }
        .contextMenu {
            Button("复制\(item.title)") {
                copySpec(item)
            }
        }
    }

    private func copySpec(_ item: SpecRow) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.value, forType: .string)
        copiedSpecID = item.id
        model.showToast("已复制\(item.title)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            if copiedSpecID == item.id { copiedSpecID = nil }
        }
    }

    private var specItems: [SpecRow] {
        var items: [SpecRow] = []
        appendSpecRow(&items, icon: "globe", title: "位置", value: bwh?.location)
        appendSpecRow(&items, icon: "network", title: "IP 地址", value: heroIP)
        appendSpecRow(&items, icon: "point.3.connected.trianglepath.dotted", title: "节点", value: bwh?.node)
        appendSpecRow(&items, icon: "desktopcomputer", title: "系统", value: bwh?.os)
        appendSpecRow(&items, icon: "shippingbox", title: "套餐", value: bwh?.plan)
        appendSpecRow(&items, icon: "cpu", title: "虚拟化", value: bwh?.vmType)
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

    private var bwh: BWHOverview? { model.overview.bwh }

    private var heroIP: String? {
        guard let ip = bwh?.ip, !ip.isEmpty else { return nil }
        return ip
    }
}
