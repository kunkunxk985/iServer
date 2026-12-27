import SwiftUI

/// Shared login editor. During setup, verified credentials stay in the wizard
/// draft until the user finishes the optional panel step.
struct BandwagonConnectionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    struct Setup {
        let draft: AppSettings
        let onNext: (AppSettings) -> Void
        let onSkip: () -> Void
    }

    var initialManualMode: Bool = false
    var setup: Setup? = nil

    @StateObject private var webAuth: BandwagonWebAuthCoordinator

    init(initialManualMode: Bool = false, setup: Setup? = nil,
         webAuth: @autoclosure @escaping () -> BandwagonWebAuthCoordinator = BandwagonWebAuthCoordinator()) {
        self.initialManualMode = initialManualMode
        self.setup = setup
        _webAuth = StateObject(wrappedValue: webAuth())
    }

    @State private var switchingAccount = false
    @State private var email = ""
    @State private var password = ""
    @State private var manualExpanded = false
    @State private var apiBaseExpanded = false

    @State private var manualVeid = ""
    @State private var manualApiKey = ""
    @State private var manualApiBase = AppSettings().bwhApiBase

    @State private var feedback: SheetVerificationFeedback = .idle
    @State private var selectedHost: String?
    @State private var operation: Task<Void, Never>?
    @State private var saving = false

    private var working: Bool {
        switch webAuth.phase {
        case .authenticating, .verificationRequired, .ready: return true
        default: return operation != nil || saving
        }
    }

    private var verificationPresented: Binding<Bool> {
        Binding(
            get: { webAuth.isTimeoutPaused },
            set: { shown in if !shown && webAuth.isTimeoutPaused { cancelVerification() } }
        )
    }

    private var isConnected: Bool { setup == nil && model.settings.bwhReady }
    private var showsCredentialForm: Bool { !isConnected || switchingAccount }

    private var primaryButtonTitle: String {
        if setup != nil { return manualExpanded ? "继续" : "登录并继续" }
        return manualExpanded ? "验证并连接" : "登录"
    }

    private var primaryEnabled: Bool {
        guard !working else { return false }
        if manualExpanded {
            return !manualVeid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !manualApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    var body: some View {
        Group {
            if setup != nil {
                credentialForm
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    ModalSheetHeader(
                        title: showsCredentialForm ? "连接搬瓦工" : "管理搬瓦工账号",
                        disabled: working,
                        onClose: closeSheet
                    )
                    if showsCredentialForm {
                        credentialForm
                    } else {
                        connectedManagementSection
                    }
                }
                .padding(24)
                .frame(width: Theme.connectionSheetWidth)
                .interactiveDismissDisabled(working)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: manualExpanded)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: switchingAccount)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: feedback)
        .onAppear {
            let values = setup?.draft ?? model.settings
            manualVeid = values.bwhVeid
            manualApiKey = values.bwhApiKey
            manualApiBase = values.bwhApiBase.isEmpty ? AppSettings().bwhApiBase : values.bwhApiBase
            if initialManualMode {
                manualExpanded = true
                switchingAccount = isConnected
            }
        }
        .sheet(isPresented: verificationPresented) {
            if let view = webAuth.webView {
                BandwagonVerificationSheet(login: webAuth, view: view, cancel: cancelVerification)
            }
        }
        .onDisappear {
            operation?.cancel()
            password = ""
            manualApiKey = ""
            webAuth.destroySession()
        }
        .onChange(of: webAuth.phase) { _, newPhase in
            handleWebAuthPhase(newPhase)
        }
    }

    private func cancelVerification() {
        webAuth.cancelVerification()
        feedback = .idle
    }

    private func copySanitizedDiagnostic() {
        model.copyDiagnosticSummary(for: "Bandwagon", record: webAuth.lastDiagnostic)
    }

    // MARK: - Connected Overview

    private var connectedManagementSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Circle()
                    .fill(model.overview.bwh?.error == nil ? Theme.success : Theme.danger)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SettingsMasking.bandwagonSummary(settings: model.settings, bwh: model.overview.bwh))
                        .font(Theme.ui(14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(model.overview.bwh?.error ?? "已配置搬瓦工连接")
                        .font(Theme.ui(12))
                        .foregroundStyle(model.overview.bwh?.error == nil ? Theme.secondaryText : Theme.pillDangerText)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
            }
            .padding(14)
            .background(Theme.sheetFieldFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )

            if feedback != .idle {
                SheetInlineFeedbackView(
                    feedback: feedback,
                    onCopyDiagnostic: copySanitizedDiagnostic
                )
                .transition(.opacity)
            }

            HStack(spacing: 12) {
                Button("切换账号") {
                    feedback = .idle
                    manualExpanded = false
                    switchingAccount = true
                }
                .buttonStyle(.borderless)
                .disabled(working)

                Button("断开", role: .destructive) {
                    operation = Task { await disconnectService() }
                }
                .buttonStyle(.borderless)
                .disabled(working)

                Spacer()

                Button("重连测试") {
                    beginVerification(
                        veid: model.settings.bwhVeid,
                        apiKey: model.settings.bwhApiKey,
                        apiBase: model.settings.bwhApiBase,
                        closeOnPass: false
                    )
                }
                .buttonStyle(.bordered)
                .disabled(working)

                Button("完成", action: closeSheet)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working)
            }
        }
    }

    // MARK: - Credentials

    @ViewBuilder
    private var credentialForm: some View {
        if case .choosingHost(let hosts) = webAuth.phase {
            hostChooser(hosts)
        } else {
            VStack(spacing: 16) {
                Picker("连接方式", selection: $manualExpanded) {
                    Text("账号登录").tag(false)
                    Text("API 密钥").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.large)
                .fixedSize()
                .disabled(working)
                .onChange(of: manualExpanded) { _, _ in
                    feedback = .idle
                    password = ""
                    webAuth.destroySession()
                }

                VStack(alignment: .leading, spacing: 10) {
                    if manualExpanded {
                        manualApiSection
                    } else {
                        ConnectionFieldGroup {
                            FlatSheetField(label: "邮箱", placeholder: "搬瓦工注册邮箱", text: $email, symbol: "envelope")
                            FlatSheetField(label: "密码", placeholder: "账号密码", text: $password, isSecure: true, symbol: "lock")
                        }
                    }
                }
                .disabled(working)
                .id(manualExpanded)

                if feedback != .idle {
                    SheetInlineFeedbackView(feedback: feedback, onCopyDiagnostic: copySanitizedDiagnostic)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if !manualExpanded {
                    Text("密码仅用于本次登录。验证后将读取主机列表和 API 密钥。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                credentialFooterActions
            }
        }
    }

    private var manualApiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConnectionFieldGroup {
                FlatSheetField(label: "VEID", placeholder: "KiwiVM 中的主机编号", text: $manualVeid, symbol: "number")
                FlatSheetField(label: "API Key", placeholder: "以 private_ 开头的密钥", text: $manualApiKey, isSecure: true, symbol: "key")
            }
            DisclosureGroup("自定义 API 地址", isExpanded: $apiBaseExpanded) {
                FlatSheetField(label: "API 地址", placeholder: AppSettings().bwhApiBase, text: $manualApiBase, symbol: "network")
                    .padding(.top, 6)
            }
            .font(.callout)
        }
    }

    private var credentialFooterActions: some View {
        HStack {
            if working {
                Spacer()
                Button("取消", action: cancelAttempt)
                    .keyboardShortcut(.cancelAction)
                    .disabled(saving || webAuth.isTimeoutPaused)
            } else {
                if let setup {
                    Button("稍后设置", action: setup.onSkip)
                        .buttonStyle(.glass)
                    Spacer()
                } else {
                    Spacer()
                    Button("取消") {
                        if isConnected && switchingAccount {
                            cancelAttempt()
                            switchingAccount = false
                        } else {
                            closeSheet()
                        }
                    }
                    .keyboardShortcut(.cancelAction)
                }
                Button(primaryButtonTitle, action: submitPrimary)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!primaryEnabled)
            }
        }
        .controlSize(setup == nil ? .regular : .large)
    }

    private func hostChooser(_ hosts: [BandwagonHost]) -> some View {
        let selected = hosts.first { $0.id == selectedHost }
        return VStack(alignment: .leading, spacing: 12) {
            Text("选择要连接的主机")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            List(hosts, selection: $selectedHost) { host in
                HStack(spacing: 10) {
                    Image(systemName: "server.rack").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host.name.isEmpty ? "KiwiVM 主机" : host.name)
                            .lineLimit(1).truncationMode(.middle)
                        Text("VEID \(SettingsMasking.maskedVeid(host.id))")
                            .foregroundStyle(.secondary).font(.caption).monospacedDigit()
                    }
                    Spacer()
                    if !host.hasKey {
                        Text("需填写密钥").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 3)
                .tag(host.id)
            }
            .listStyle(.inset)
            .frame(height: min(174, CGFloat(hosts.count) * 52 + 12))
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityLabel("在用主机")
            if selected?.hasKey == false {
                Text("官网未提供这台主机的 API 密钥。可从 KiwiVM 复制密钥后手动连接。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("返回登录", action: cancelAttempt)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(selected?.hasKey == false ? "填写 API 密钥" : "连接主机") {
                    useService(id: selectedHost)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selected == nil)
            }
            .controlSize(setup == nil ? .regular : .large)
        }
    }

    // MARK: - Submission

    private func submitPrimary() {
        guard primaryEnabled else { return }
        if !manualExpanded {
            feedback = .running("正在连接搬瓦工…")
            webAuth.startLogin(email: email, password: &password)
            return
        }

        let veid = manualVeid.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = manualApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = manualApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = address.isEmpty ? AppSettings().bwhApiBase : address
        if let setup {
            // Keep manual setup available offline.
            var updated = setup.draft
            updated.bwhVeid = veid
            updated.bwhApiKey = key
            updated.bwhApiBase = base
            setup.onNext(updated)
            return
        }
        beginVerification(veid: veid, apiKey: key, apiBase: base)
    }

    private func handleWebAuthPhase(_ phase: BandwagonWebAuthCoordinator.Phase) {
        switch phase {
        case .idle: break
        case .authenticating(let step): feedback = .running(step)
        case .verificationRequired: feedback = .running("正在等待官网验证…")
        case .choosingHost(let hosts):
            selectedHost = hosts.count == 1 ? hosts.first?.id : nil
            feedback = .idle
        case .ready: useService()
        case .failed(let reason): feedback = .failed(reason)
        }
    }

    private func useService(id: String? = nil) {
        guard let selection = webAuth.takeService(id: id) else { return }
        selectedHost = nil
        // Account login never forwards the selected key to a previous manual endpoint.
        let base = AppSettings().bwhApiBase
        guard let key = selection.apiKey else {
            manualVeid = selection.host.id
            manualApiKey = ""
            manualApiBase = base
            manualExpanded = true
            return
        }
        beginVerification(veid: selection.host.id, apiKey: key, apiBase: base)
    }

    private func beginVerification(veid: String, apiKey: String, apiBase: String, closeOnPass: Bool = true) {
        guard operation == nil else { return }
        feedback = .running("正在确认主机连接…")
        var candidate = setup?.draft ?? model.settings
        candidate.bwhVeid = veid
        candidate.bwhApiKey = apiKey
        candidate.bwhApiBase = apiBase
        candidate.xuiApiToken = ""
        candidate.xuiTwoFactor = ""

        operation = Task {
            let started = ContinuousClock.now
            do {
                try await BWHClient.verifyConnection(candidate)
                try Task.checkCancellation()
                if let setup {
                    operation = nil
                    setup.onNext(candidate)
                    return
                }
                let elapsed = ContinuousClock.now - started
                let ms = max(1, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
                if closeOnPass {
                    saving = true
                    let didSave = await model.saveSettings(candidate)
                    saving = false
                    guard !Task.isCancelled else { return }
                    if didSave {
                        dismiss()
                    } else {
                        feedback = .failed("未能保存连接，请检查本机配置目录的写入权限。")
                    }
                } else {
                    feedback = .passed(milliseconds: ms)
                }
            } catch {
                guard !Task.isCancelled else { return }
                feedback = .failed(BWHError.safeMessage(error))
            }
            operation = nil
        }
    }

    private func cancelAttempt() {
        guard !saving else { return }
        operation?.cancel()
        operation = nil
        password = ""
        selectedHost = nil
        feedback = .idle
        webAuth.destroySession()
    }

    private func disconnectService() async {
        saving = true
        feedback = .running("正在移除本机连接…")
        var cleared = model.settings
        cleared.bwhVeid = ""
        cleared.bwhApiKey = ""
        cleared.xuiApiToken = ""
        cleared.xuiTwoFactor = ""
        let didSave = await model.saveSettings(cleared)
        saving = false
        operation = nil
        if didSave {
            closeSheet()
        } else {
            feedback = .failed("未能断开连接，请检查本机配置目录的写入权限。")
        }
    }

    private func closeSheet() {
        cancelAttempt()
        dismiss()
    }
}
