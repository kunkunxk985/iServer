import SwiftUI

/// Read-only companion to the table. All values follow its current search
/// and filter, and the full editor still opens only on an explicit action.
struct ClientSummary: View {
    let layout: DashboardLayout
    let rows: [Client]
    let isFiltered: Bool
    let selected: Client?
    let onlineUnknown: Bool
    let open: (Client.ID) -> Void
    let clearSelection: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: layout.gap) {
                totals
                    .dashboardPanel(inset: layout.inset)
                if let selected {
                    preview(selected)
                        .dashboardPanel(inset: layout.inset)
                } else if !rows.isEmpty {
                    quotaSummary
                }
            }
        }
        .scrollClipDisabled()
        .scrollBounceBehavior(.basedOnSize)
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHeader(title: isFiltered ? "筛选结果" : "用量汇总") {
                Text("\(rows.count) 个客户端")
                    .foregroundStyle(.secondary)
            }
            HeroFigureText(value: ByteFormat.string(ClientList.totalUsage(rows)), size: 30)
            Divider()
            HStack(spacing: 12) {
                ForEach([ClientFilter.online, .warn, .off], id: \.self) { filter in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(filter.title(onlineUnknown: onlineUnknown))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("\(rows.count(where: filter.includes))")
                            .font(.title2.weight(.medium).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private var quotaSummary: some View {
        let limited = ClientList.highestQuotaUsage(rows)
        if !limited.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                PanelHeader(title: "配额使用率")
                ForEach(limited) { client in
                    Button { open(client.id) } label: {
                        VStack(spacing: 7) {
                            HStack {
                                Text(client.name).lineLimit(1)
                                Spacer()
                                Text(client.quotaPercentText ?? "—")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            UsageBar(value: client.quotaFraction, tint: client.quotaTint, height: 5)
                        }
                        .padding(8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modifier(RowHighlight())
                    .padding(.horizontal, -8)
                    .help("查看 \(client.name) 的详情")
                }
            }
            .dashboardPanel(inset: layout.inset)
        }
    }

    private func preview(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHeader(title: "所选客户端") {
                Button("取消选择", systemImage: "xmark", action: clearSelection)
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .help("取消选择 (Esc)")
            }
            HStack {
                Text(client.name).font(.headline).lineLimit(2).help(client.name)
                Spacer()
                ClientStatusLabel(client: client, onlineUnknown: onlineUnknown)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                detail("已用流量", ByteFormat.string(client.used))
                if client.down != nil || client.up != nil {
                    HStack(spacing: 18) {
                        transfer("下载", icon: "arrow.down", tint: Theme.chartDownload, bytes: client.down)
                        transfer("上传", icon: "arrow.up", tint: Theme.chartUpload, bytes: client.up)
                    }
                }
            }
            VStack(spacing: 9) {
                detail("配额", (client.total ?? 0) > 0 ? ByteFormat.string(client.total) : "不限")
                if let balance = client.quotaBalance, let percent = client.quotaPercentText {
                    UsageBar(value: client.quotaFraction, tint: client.quotaTint, height: 5)
                    HStack {
                        Text("已用 \(percent)").foregroundStyle(.secondary)
                        Spacer()
                        Text(balance < 0 ? "超出 \(ByteFormat.string(-balance))" : "剩余 \(ByteFormat.string(balance))")
                            .foregroundStyle(balance <= 0 ? Theme.pillDangerText : Color.primary)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
            detail("上次在线", client.activityRecord(onlineUnknown: onlineUnknown).lastOnlineText())
            detail(client.expiryWarning ?? "到期", client.expiryLabel())
            Divider()
            PanelLink(title: "查看详情") { open(client.id) }
        }
        .monospacedDigit()
    }

    private func transfer(_ label: String, icon: String, tint: Color, bytes: Int?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
            Text(label).foregroundStyle(.secondary)
            Text(ByteFormat.string(bytes))
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
