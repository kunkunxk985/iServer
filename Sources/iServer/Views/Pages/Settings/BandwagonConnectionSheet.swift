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

    @StateObject private var webAuth = BandwagonWebAuthCoordinator()

    @State private var switchingAccount = false
    @State private var email = ""
    @State private var password = ""
    @State private var manualExpanded = false
    @State private var apiBaseExpanded = false

    @State private var manualVeid = ""
    @State private var manualApiKey = ""
    @State private var manualApiBase = "https://api.64clouds.com/v1"

    @State private var feedback: SheetVerificationFeedback = .idle
    @State private var working = false

    private var isConnected: Bool { model.settings.bwhReady }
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isShowingVerification)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: feedback)
        .onAppear {
            let values = setup?.draft ?? model.settings
            manualVeid = values.bwhVeid
            manualApiKey = values.bwhApiKey
            manualApiBase = values.bwhApiBase.isEmpty ? AppSettings().bwhApiBase : values.bwhApiBase
            if initialManualMode {
                manualExpanded = true
                switchingAccount = isConnected
            } else if !isConnected && setup == nil {
                webAuth.prewarm()
            }
        }
        .onDisappear {
            password = ""
            webAuth.destroySession()
        }
        .onChange(of: webAuth.phase) { _, newPhase in
            handleWebAuthPhase(newPhase)
        }
    }

    private var isShowingVerification: Bool {
        if case .verificationRequired = webAuth.phase { return true }
        return false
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
                    webAuth.prewarm()
                }
                .buttonStyle(.borderless)
                .disabled(working)

                Button("断开", role: .destructive) {
                    Task { await disconnectService() }
                }
                .buttonStyle(.borderless)
                .disabled(working)

                Spacer()

                Button("重连测试") {
                    Task {
                        await verifyAndPersist(
                            veid: model.settings.bwhVeid,
                            apiKey: model.settings.bwhApiKey,
                            apiBase: model.settings.bwhApiBase,
                            closeOnPass: false
                        )
                    }
                }
                .buttonStyle(.bordered)
                .disabled(working)

                Button("完成", action: closeSheet)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working)
            }
        }
    }

    // MARK: - Credential Forms

    private var credentialForm: some View {
        VStack(spacing: 20) {
            if !isShowingVerification {
                Picker("连接方式", selection: $manualExpanded) {
                    Text("账号登录").tag(false)
                    Text("API 密钥").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(working)
                .onChange(of: manualExpanded) { _, isManual in
                    feedback = .idle
                    if isManual {
                        password = ""
                        webAuth.destroySession()
                    } else if setup == nil {
                        webAuth.prewarm()
                    }
                }
            }
            if manualExpanded {
                manualApiSection.disabled(working)
            } else {
                directLoginSection
            }
            if feedback != .idle {
                SheetInlineFeedbackView(feedback: feedback, onCopyDiagnostic: copySanitizedDiagnostic)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            credentialFooterActions
        }
    }

    @ViewBuilder
    private var directLoginSection: some View {
        if case .verificationRequired(let hint) = webAuth.phase {
            VStack(alignment: .leading, spacing: 8) {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(Theme.pillWarningText)
                    .fixedSize(horizontal: false, vertical: true)
                BandwagonInlineVerificationWebView(webView: webAuth.webView)
                    .frame(height: 248)
                    .clipShape(.rect(cornerRadius: 10))
            }
        } else {
            VStack(alignment: .leading, spacing: 13) {
                FlatSheetField(label: "邮箱", placeholder: "搬瓦工注册邮箱", text: $email)
                FlatSheetField(label: "密码", placeholder: "账号密码", text: $password, isSecure: true)
            }
            .disabled(working)
        }
    }

    private var manualApiSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            FlatSheetField(label: "VEID", placeholder: "KiwiVM 中的 VEID", text: $manualVeid)
            FlatSheetField(label: "API Key", placeholder: "以 private_ 开头的密钥", text: $manualApiKey, isSecure: true)
            DisclosureGroup("自定义 API 地址", isExpanded: $apiBaseExpanded) {
                FlatSheetField(label: "API 地址", placeholder: AppSettings().bwhApiBase, text: $manualApiBase)
                    .padding(.top, 6)
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private var credentialFooterActions: some View {
        if isShowingVerification {
            Button("返回登录") {
                webAuth.cancelVerification()
                feedback = .idle
            }
            .keyboardShortcut(.cancelAction)
        } else if let setup {
            HStack {
                Button("稍后设置", action: setup.onSkip)
                    .disabled(working)
                Spacer()
                Button(primaryButtonTitle, action: submitPrimary)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!primaryEnabled)
            }
            .controlSize(.large)
        } else {
            HStack {
                Spacer()
                Button("取消") {
                    if isConnected && switchingAccount {
                        password = ""
                        feedback = .idle
                        webAuth.destroySession()
                        switchingAccount = false
                    } else {
                        closeSheet()
                    }
                }
                .keyboardShortcut(.cancelAction)
                .disabled(working)
                Button(primaryButtonTitle, action: submitPrimary)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!primaryEnabled)
            }
        }
    }

    // MARK: - Actions

    private func submitPrimary() {
        guard primaryEnabled else { return }
        if manualExpanded {
            let cleanVeid = manualVeid.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanKey = manualApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanBase = manualApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
            if let setup {
                // Manual setup also works offline, as in the original wizard.
                var updated = setup.draft
                updated.bwhVeid = cleanVeid
                updated.bwhApiKey = cleanKey
                updated.bwhApiBase = cleanBase.isEmpty ? AppSettings().bwhApiBase : cleanBase
                setup.onNext(updated)
                return
            }
            Task {
                await verifyAndPersist(
                    veid: cleanVeid,
                    apiKey: cleanKey,
                    apiBase: cleanBase.isEmpty ? "https://api.64clouds.com/v1" : cleanBase,
                    closeOnPass: true
                )
            }
        } else {
            working = true
            feedback = .running("正在登录搬瓦工官网…")
            webAuth.startLogin(email: email, password: &password)
        }
    }

    private func handleWebAuthPhase(_ phase: BandwagonWebAuthCoordinator.Phase) {
        switch phase {
        case .idle:
            break
        case .authenticating(let step):
            working = true
            feedback = .running(step)
        case .verificationRequired:
            working = false
            feedback = .idle
        case .extracted(let veid, let apiKey):
            password = ""
            Task {
                await verifyAndPersist(
                    veid: veid,
                    apiKey: apiKey,
                    apiBase: manualApiBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "https://api.64clouds.com/v1"
                        : manualApiBase.trimmingCharacters(in: .whitespacesAndNewlines),
                    closeOnPass: true
                )
            }
        case .failed(let reason):
            password = ""
            working = false
            feedback = .failed(reason)
        }
    }

    private func verifyAndPersist(
        veid: String,
        apiKey: String,
        apiBase: String,
        closeOnPass: Bool
    ) async {
        working = true
        feedback = .running("正在验证 API 连通性…")
        var candidate = setup?.draft ?? model.settings
        candidate.bwhVeid = veid
        candidate.bwhApiKey = apiKey
        candidate.bwhApiBase = apiBase
        candidate.xuiApiToken = ""
        candidate.xuiTwoFactor = ""

        let started = ContinuousClock.now
        do {
            _ = try await BWHClient.fetch(candidate)
            if let setup {
                working = false
                webAuth.destroySession()
                setup.onNext(candidate)
                return
            }
            let elapsed = ContinuousClock.now - started
            let ms = max(1, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
            let didSave = await model.saveSettings(candidate)
            working = false
            guard didSave else {
                feedback = .failed("凭证无法写入本机钥匙串或配置文件，请检查目录权限。")
                return
            }
            password = ""
            webAuth.destroySession()
            feedback = .passed(milliseconds: ms)
            if closeOnPass {
                try? await Task.sleep(for: .milliseconds(420))
                dismiss()
            }
        } catch {
            working = false
            feedback = .failed(BWHError.safeMessage(error))
        }
    }

    private func disconnectService() async {
        guard !working else { return }
        working = true
        feedback = .running("正在清除本机凭证…")
        var cleared = model.settings
        cleared.bwhVeid = ""
        cleared.bwhApiKey = ""
        cleared.xuiApiToken = ""
        cleared.xuiTwoFactor = ""
        let didSave = await model.saveSettings(cleared)
        working = false
        if didSave {
            password = ""
            manualVeid = ""
            manualApiKey = ""
            webAuth.destroySession()
            dismiss()
        } else {
            feedback = .failed("断开失败，无法更新本机设置文件。")
        }
    }

    private func closeSheet() {
        password = ""
        webAuth.destroySession()
        dismiss()
    }
}
