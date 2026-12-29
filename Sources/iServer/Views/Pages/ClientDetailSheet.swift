import AppKit
import SwiftUI

/// System sheet for subscriptions, usage and limits. Writes always require
/// the explicit action in a native confirmation alert.
struct ClientDetailSheet: View {
    @Environment(AppModel.self) private var model
    let clientID: String
    var followsClientList = false

    @State private var working = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var pending: PendingAction?

    @State private var editing = false

    private struct PendingAction: Identifiable {
        enum Kind { case enable(Bool), reset, save(ClientChanges) }
        let id = UUID()
        let kind: Kind
        let title: String
        let message: String
        let confirm: String
        let destructive: Bool
    }

    var body: some View {
        Group {
            if let client = model.overview.xui?.clients?.first(where: { $0.id == clientID }) {
                content(client)
            } else {
                missing
                    .padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 700)
        .interactiveDismissDisabled(working || editing || pending != nil)
        .alert(pending?.title ?? "", isPresented: showingConfirmation, presenting: pending) { action in
            Button("取消", role: .cancel) {
                pending = nil
            }
            Button(action.confirm, role: action.destructive ? .destructive : nil) { run(action) }
        } message: { action in
            Text(action.message)
        }
    }

    private var showingConfirmation: Binding<Bool> {
        Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        )
    }

    /// Esc cancels a pending confirmation or open inline editor first, then closes the modal.
    private func handleEscape() {
        guard !working else { return }
        if pending != nil {
            pending = nil
            return
        }
        if editing {
            editing = false
            return
        }
        model.inspectedClientID = nil
    }

    private func closeModal() {
        pending = nil
        model.inspectedClientID = nil
    }

    private var allClients: [Client] {
        let all = model.overview.xui?.clients ?? []
        guard followsClientList else { return all }
        let rows = model.clientList.visible(in: all)
        return rows.contains { $0.id == clientID } ? rows : all
    }

    private func stepClient(_ delta: Int) {
        let list = allClients
        guard let idx = list.firstIndex(where: { $0.id == clientID }) else { return }
        let next = idx + delta
        guard next >= 0, next < list.count else { return }
        pending = nil
        errorMessage = nil
        notice = nil
        editing = false
        model.inspectedClientID = list[next].id
    }

    // MARK: - Client details

    private func content(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(client)
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 14)
            CardDivider()

            ScrollView {
                modalSections(client)
            }
            .scrollBounceBehavior(.basedOnSize)

            CardDivider()
            footerBar
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
        }
        .onAppear {
            if DevSnapshot.directory != nil { editing = true }
        }
    }

    private func modalSections(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            stats(client)
            ClientSubscriptionView(client: client)
            management(client)
            if let errorMessage {
                StatusBanner(
                    title: "操作没有完成",
                    message: errorMessage,
                    icon: "exclamationmark.triangle.fill",
                    tint: Theme.pillWarningText
                )
            } else if let notice {
                StatusBanner(
                    title: "操作已完成",
                    message: notice,
                    icon: "checkmark.circle.fill",
                    tint: Theme.pillSuccessText
                )
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
    }

    private var footerBar: some View {
        let clients = allClients
        return HStack(spacing: 8) {
            if working {
                ProgressView()
                    .controlSize(.small)
                Text("正在提交到面板…")
                    .font(Theme.ui(12))
                    .foregroundStyle(Theme.secondaryText)
            } else if clients.count > 1, let idx = clients.firstIndex(where: { $0.id == clientID }) {
                HStack(spacing: 5) {
                    ControlGroup {
                        Button("上一个客户端", systemImage: "chevron.up") { stepClient(-1) }
                            .disabled(idx == 0)
                            .keyboardShortcut(.upArrow, modifiers: [])
                            .help("上一个客户端")
                        Button("下一个客户端", systemImage: "chevron.down") { stepClient(1) }
                            .disabled(idx >= clients.count - 1)
                            .keyboardShortcut(.downArrow, modifiers: [])
                            .help("下一个客户端")
                    }
                    .labelStyle(.iconOnly)
                    .disabled(editing)

                    Text("\(idx + 1) / \(clients.count)")
                        .font(Theme.figure(11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.leading, 4)
                }
            }
            Spacer()
            Button("完成", action: closeModal)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(working || editing)
        }
    }

    private func header(_ client: Client) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(client.name)
                    .font(Theme.ui(18, weight: .semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .help(client.name)
                let sub = subtitle(client)
                if !sub.isEmpty {
                    Text(sub)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .textSelection(.enabled)
                        .help(sub)
                }
            }
            Spacer(minLength: 8)
            ClientStatusLabel(client: client, onlineUnknown: model.overview.xui?.onlineUnknown == true)
            Button("关闭", systemImage: "xmark", action: handleEscape)
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .keyboardShortcut(.cancelAction)
                .disabled(working)
                .help(editing ? "取消编辑 (Esc)" : "关闭 (Esc)")
        }
    }

    private func stats(_ client: Client) -> some View {
        HStack(alignment: .top, spacing: 14) {
            detailStat(
                title: "已用",
                value: ByteFormat.string(client.used),
                detail: Text("\(Image(systemName: "arrow.up")) \(ByteFormat.string(client.up))  \(Image(systemName: "arrow.down")) \(ByteFormat.string(client.down))")
            )
            StatDivider(height: 44)
            detailStat(
                title: "配额",
                value: (client.total ?? 0) > 0 ? ByteFormat.string(client.total) : "不限",
                detail: client.quotaPercentText.map { Text("已用 \($0)") }
            )
            StatDivider(height: 44)
            detailStat(title: "到期", value: expiryText(client), detail: client.expiryWarning.map { Text($0) })
        }
    }

    private func detailStat(title: String, value: String, detail: Text?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(Theme.label)
                .foregroundStyle(Theme.secondaryText)
            Text(value)
                .font(Theme.number(20))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(minHeight: 24)
            if let detail {
                detail
                    .font(Theme.label)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 管理

    private func management(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("管理")
                .padding(.bottom, 6)

            actionRow(title: "启用", detail: "停用后该客户端立即无法连接，数据与配额保留。") {
                Toggle("启用", isOn: Binding(
                    get: { client.enable != false },
                    set: { newValue in
                        askToggle(client, enable: newValue)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(working)
            }

            CardDivider()

            actionRow(title: "配额与到期", detail: editing ? nil : limitsSummary(client)) {
                if !editing {
                    Button("编辑") { editing = true }
                    .disabled(working)
                }
            }
            if editing {
                ClientLimitsEditor(client: client, working: working, editing: $editing) { changes in
                    askSave(client, changes: changes)
                }
                .id(client.id)
                .padding(.bottom, 12)
            }

            CardDivider()

            actionRow(title: "重置流量", detail: "上传与下载用量会清零。面板会重新启用已停用的客户端。") {
                Button("重置…", role: .destructive) {
                    askReset(client)
                }
                .disabled(working)
            }
        }
    }

    private func actionRow<Trailing: View>(
        title: String,
        detail: String?,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.ui(13.5, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(Theme.ui(12))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.vertical, 10)
    }

    // MARK: - Confirmation

    private func askToggle(_ client: Client, enable: Bool) {
        pending = PendingAction(
            kind: .enable(enable),
            title: enable ? "启用「\(client.name)」？" : "停用「\(client.name)」？",
            message: enable
                ? "该客户端将恢复连接。"
                : "该客户端会立即断开且无法再连接，直到重新启用。已用流量和配额不受影响。",
            confirm: enable ? "启用" : "停用",
            destructive: !enable
        )
    }

    private func askReset(_ client: Client) {
        pending = PendingAction(
            kind: .reset,
            title: "重置「\(client.name)」的流量？",
            message: client.enable == false
                ? "已用的 \(ByteFormat.string(client.used)) 会清零，此操作无法撤销。面板会同时重新启用这个客户端。"
                : "已用的 \(ByteFormat.string(client.used)) 会清零，此操作无法撤销。",
            confirm: "重置流量",
            destructive: true
        )
    }

    private func askSave(_ client: Client, changes: ClientChanges) {
        var lines: [String] = []
        if let total = changes.totalBytes {
            lines.append("配额：\(quotaText(client.total ?? 0)) → \(quotaText(total))")
        }
        if let expiry = changes.expiryTime {
            lines.append("到期：\(expiryText(client)) → \(expiry == 0 ? "永不过期" : DateFormats.string("yyyy年M月d日", Date(timeIntervalSince1970: Double(expiry) / 1000)))")
        }
        pending = PendingAction(
            kind: .save(changes),
            title: "修改「\(client.name)」？",
            message: lines.joined(separator: "\n"),
            confirm: "保存到面板",
            destructive: false
        )
    }

    private func run(_ action: PendingAction) {
        guard let client = model.overview.xui?.clients?.first(where: { $0.id == clientID }) else { return }
        working = true
        errorMessage = nil
        notice = nil
        pending = nil
        Task {
            do {
                switch action.kind {
                case .enable(let enable):
                    try await model.updateClient(client, changes: ClientChanges(enable: enable))
                    notice = enable ? "已启用" : "已停用"
                case .reset:
                    try await model.resetTraffic(client)
                    notice = "流量已重置"
                case .save(let changes):
                    try await model.updateClient(client, changes: changes)
                    editing = false
                    notice = "已保存到面板"
                }
            } catch {
                errorMessage = XUIError.safeMessage(error)
            }
            working = false
        }
    }

    // MARK: - Text

    private func subtitle(_ client: Client) -> String {
        var parts: [String] = []
        if let email = client.email, !email.isEmpty, email != client.name { parts.append(email) }
        if let inbound = client.inbound, !inbound.isEmpty { parts.append(inbound) }
        if let proto = client.protocol, !proto.isEmpty { parts.append(proto.uppercased()) }
        return parts.joined(separator: " · ")
    }

    private func quotaText(_ bytes: Int) -> String {
        bytes > 0 ? ByteFormat.string(bytes) : "不限"
    }

    private func expiryText(_ client: Client) -> String {
        if let date = client.expiryDate { return DateFormats.string("yyyy年M月d日", date) }
        if let days = client.delayedStartDays { return "首次使用后 \(days) 天" }
        return "永不过期"
    }

    private func limitsSummary(_ client: Client) -> String {
        "配额 \(quotaText(client.total ?? 0)) · 到期 \(expiryText(client))"
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(Theme.heading)
    }

    private var missing: some View {
        StatusCard(
            title: "该客户端已不在当前面板列表中",
            message: "它可能已在面板侧被移除或重命名。",
            icon: "person.2.slash",
            tint: .secondary,
            action: { closeModal() },
            actionTitle: "关闭"
        )
        .onKeyPress(.return) {
            closeModal()
            return .handled
        }
    }
}
