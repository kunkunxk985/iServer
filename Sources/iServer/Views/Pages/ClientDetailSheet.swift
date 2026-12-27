import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// System sheet for subscriptions, usage and limits. Writes always require
/// the explicit action in a native confirmation alert.
struct ClientDetailSheet: View {
    @Environment(AppModel.self) private var model
    let clientID: String
    var followsClientList = false

    @State private var link: LinkState = .loading
    @State private var linkFormat: SubscriptionLink.Format = .standard
    @State private var linkCopied = false
    @State private var qrCopied = false
    @State private var working = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var pending: PendingAction?

    @State private var editing = false
    @FocusState private var quotaFocused: Bool
    @State private var form = LimitsForm()
    @State private var formStart = LimitsForm()

    private enum LinkState: Equatable {
        case loading
        case ready([SubscriptionLink])
        case unavailable(String)
    }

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
        .onDisappear { model.quotaFieldFocused = false }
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
            if let client = model.overview.xui?.clients?.first(where: { $0.id == clientID }) {
                resetForm(client)
            }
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

            ViewThatFits(in: .vertical) {
                modalSections(client)
                ScrollView {
                    modalSections(client)
                }
            }

            CardDivider()
            footerBar
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
        }
        .task(id: "\(client.id)|\(client.subId ?? "")") {
            resetForm(client)
            linkCopied = false
            qrCopied = false
            errorMessage = nil
            notice = nil
            link = .loading
            await loadLink(client)
        }
        .onAppear {
            resetForm(client)
            if DevSnapshot.directory != nil { editing = true }
        }
        .onChange(of: quotaFocused) { _, focused in
            model.quotaFieldFocused = focused
        }
        .onChange(of: model.subscriptionCopyCount) { _, _ in
            linkCopied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { linkCopied = false }
        }
    }

    private func modalSections(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            stats(client)
            subscription(client)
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
                detail: client.percent.map { Text("已用 \(Int($0.rounded()))%") }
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

    // MARK: - 订阅

    private func subscription(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                sectionTitle("订阅")
                if case .ready = link {
                    Text("⌘C 快速复制")
                        .font(Theme.label)
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer()
                if case .ready(let links) = link, links.count > 1 {
                    Picker("订阅格式", selection: $linkFormat) {
                        ForEach(links.map(\.format), id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            switch link {
            case .loading:
                SubscriptionLinkSkeleton()
            case .unavailable(let reason):
                Text(reason)
                    .font(Theme.ui(12.5))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            case .ready(let links):
                let current = links.first { $0.format == linkFormat } ?? links[0]
                let url = current.url
                HStack(alignment: .center, spacing: 14) {
                    QRCodeView(text: url)
                        .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 9) {
                        Text(current.format.hint)
                            .font(Theme.ui(12))
                            .foregroundStyle(Theme.secondaryText)
                        Text(url)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button(
                                linkCopied ? "已复制链接" : "复制链接",
                                systemImage: linkCopied ? "checkmark" : "doc.on.doc"
                            ) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url, forType: .string)
                                linkCopied = true
                                model.showToast("已复制「\(client.name)」的订阅链接")
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { linkCopied = false }
                            }

                            Button(
                                qrCopied ? "已复制图片" : "复制二维码",
                                systemImage: qrCopied ? "checkmark" : "qrcode"
                            ) {
                                if let qrImage = QRCodeView.exportImage(for: url) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.writeObjects([qrImage])
                                    qrCopied = true
                                    model.showToast("已复制二维码图片，可直接粘贴发送")
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { qrCopied = false }
                                }
                            }
                            .help("复制高清二维码图片到剪贴板，可直接粘贴到聊天软件")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .insetSurface()
                .onChange(of: linkFormat) {
                    linkCopied = false
                    qrCopied = false
                }
            }
        }
    }

    private func loadLink(_ client: Client) async {
        guard client.subId?.isEmpty == false else {
            link = .unavailable("这个客户端没有订阅 ID，面板里为它生成一个后才会有订阅链接。")
            return
        }
        do {
            let links = try await model.subscriptionLinks(for: client)
            guard !Task.isCancelled else { return }
            if !links.isEmpty {
                if !links.contains(where: { $0.format == linkFormat }) { linkFormat = links[0].format }
                link = .ready(links)
            } else {
                link = .unavailable("面板没有开启订阅服务。在 3X-UI 的「面板设置 → 订阅」里启用后即可在这里取得链接。")
            }
        } catch {
            guard !Task.isCancelled else { return }
            link = .unavailable("读取订阅设置失败：\(XUIError.safeMessage(error))")
        }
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
                    Button("编辑") {
                        resetForm(client)
                        editing = true
                    }
                    .disabled(working)
                }
            }
            if editing {
                limitsEditor(client)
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

    private func limitsEditor(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("配额")
                        .font(Theme.label)
                        .foregroundStyle(Theme.secondaryText)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            TextField("配额", value: $form.quotaGB, format: .number.precision(.fractionLength(0...2)), prompt: Text(""))
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                                .focused($quotaFocused)
                                .frame(width: 96)
                                .disabled(form.unlimited)
                                .multilineTextAlignment(.trailing)
                            Text("GB")
                                .font(Theme.ui(12.5))
                                .foregroundStyle(Theme.secondaryText)
                            Toggle("不限", isOn: $form.unlimited)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                                .font(Theme.ui(12.5))
                                .padding(.leading, 4)
                        }
                        HStack(spacing: 6) {
                            ForEach([50.0, 100.0, 200.0, 500.0], id: \.self) { gb in
                                presetChip(
                                    "\(Int(gb))G",
                                    active: !form.unlimited && abs(form.quotaGB - gb) < 0.01
                                ) {
                                    form.unlimited = false
                                    form.quotaGB = gb
                                }
                            }
                        }
                    }
                }
                GridRow {
                    Text("到期")
                        .font(Theme.label)
                        .foregroundStyle(Theme.secondaryText)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            DatePicker("到期日", selection: $form.expiry, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.field)
                                .disabled(form.neverExpires)
                            Toggle("永不过期", isOn: $form.neverExpires)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                                .font(Theme.ui(12.5))
                                .padding(.leading, 4)
                        }
                        HStack(spacing: 6) {
                            presetChip("+7天", active: false) { extendExpiry(days: 7, from: client) }
                            presetChip("+30天", active: false) { extendExpiry(days: 30, from: client) }
                            presetChip("+90天", active: false) { extendExpiry(days: 90, from: client) }
                            presetChip("+1年", active: false) { extendExpiry(days: 365, from: client) }
                        }
                    }
                }
            }
            if let days = client.delayedStartDays {
                Text("当前设置为「首次使用后 \(days) 天到期」。只改配额会保留此设置。")
                    .font(Theme.ui(11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") {
                    editing = false
                    resetForm(client)
                }
                Button("保存…") { askSave(client) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(working || changes(for: client).isEmpty || (!form.unlimited && form.quotaGB <= 0))
            }
        }
        .padding(14)
        .insetSurface()
    }

    private func presetChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(active)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func extendExpiry(days: Int, from client: Client) {
        let now = Date()
        let anchor: Date
        if let existing = client.expiryDate, existing > now {
            anchor = existing
        } else {
            anchor = now
        }
        form.neverExpires = false
        form.expiry = Calendar.current.date(byAdding: .day, value: days, to: anchor) ?? anchor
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

    private func askSave(_ client: Client) {
        let changes = changes(for: client)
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
                if let updated = model.overview.xui?.clients?.first(where: { $0.id == clientID }) {
                    resetForm(updated)
                }
            } catch {
                errorMessage = XUIError.safeMessage(error)
            }
            working = false
        }
    }

    // MARK: - Form

    private struct LimitsForm: Equatable {
        var quotaGB: Double = 0
        var unlimited = true
        var expiry = Date()
        var neverExpires = true
    }

    private static let gib = 1_073_741_824.0

    private func resetForm(_ client: Client) {
        var next = LimitsForm()
        let total = client.total ?? 0
        next.unlimited = total <= 0
        next.quotaGB = total > 0 ? (Double(total) / Self.gib * 100).rounded() / 100 : 100
        if let date = client.expiryDate {
            next.expiry = date
            next.neverExpires = false
        } else {
            next.expiry = Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()
            next.neverExpires = client.delayedStartDays == nil
        }
        form = next
        formStart = next
    }

    private func changes(for client: Client) -> ClientChanges {
        var changes = ClientChanges()
        if form.unlimited != formStart.unlimited || (!form.unlimited && form.quotaGB != formStart.quotaGB) {
            changes.totalBytes = form.unlimited ? 0 : Int((form.quotaGB * Self.gib).rounded())
        }
        let sameDay = Calendar.current.isDate(form.expiry, inSameDayAs: formStart.expiry)
        if form.neverExpires != formStart.neverExpires || (!form.neverExpires && !sameDay) {
            if form.neverExpires {
                changes.expiryTime = 0
            } else {
                let start = Calendar.current.startOfDay(for: form.expiry)
                let end = Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: start) ?? form.expiry
                changes.expiryTime = Int(end.timeIntervalSince1970 * 1000)
            }
        }
        return changes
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

/// QR code rendered via lightweight CPU CoreImage context so opening the modal
/// never stalls `@MainActor` compiling Metal shaders.
struct QRCodeView: View {
    let text: String

    private static let context = CIContext(options: [.useSoftwareRenderer: true])
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Group {
            if let image = Self.image(for: text) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                    .accessibilityLabel("订阅链接二维码")
            } else {
                Theme.fill
            }
        }
    }

    static func image(for text: String) -> NSImage? {
        let key = text as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = context.createCGImage(output, from: output.extent) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
        cache.setObject(image, forKey: key)
        return image
    }

    static func exportImage(for text: String, canvasSize: CGFloat = 480) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let raw = filter.outputImage else { return nil }
        let inset: CGFloat = 36
        let inner = canvasSize - inset * 2
        let scale = min(inner / raw.extent.width, inner / raw.extent.height)
        let scaled = raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        let rendered = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
        rendered.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize)).fill()
        NSGraphicsContext.current?.imageInterpolation = .none
        let drawWidth = scaled.extent.width
        let drawHeight = scaled.extent.height
        let originX = (canvasSize - drawWidth) / 2
        let originY = (canvasSize - drawHeight) / 2
        NSImage(cgImage: cgImage, size: NSSize(width: drawWidth, height: drawHeight))
            .draw(in: NSRect(x: originX, y: originY, width: drawWidth, height: drawHeight))
        rendered.unlockFocus()
        return rendered
    }
}

private extension SubscriptionLink.Format {
    var title: String {
        switch self {
        case .standard: "通用"
        case .clash: "Clash"
        }
    }

    var hint: String {
        switch self {
        case .standard: "小火箭、v2rayN 等客户端直接导入"
        case .clash: "Clash Verge、Mihomo 等客户端直接导入"
        }
    }
}
