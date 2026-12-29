import SwiftUI

/// Centered native macOS Modal Sheet for 3X-UI panel connection & management.
struct XUIConnectionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var editingCredentials = false
    @State private var baseUrl = ""
    @State private var username = ""
    @State private var password = ""
    @State private var feedback: SheetVerificationFeedback = .idle
    @State private var verificationTask: Task<Void, Never>?
    @State private var saving = false
    private var working: Bool { verificationTask != nil || saving }

    private var isConnected: Bool { model.settings.xuiReady }
    private var showsCredentialForm: Bool { !isConnected || editingCredentials }

    private var primaryEnabled: Bool {
        !working
            && !baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ModalSheetHeader(
                title: showsCredentialForm ? "连接 3X-UI" : "管理 3X-UI",
                disabled: saving,
                onClose: { cancelVerification(); dismiss() }
            )

            if !showsCredentialForm {
                connectedManagementSection
            } else {
                PanelConnectionFields(address: $baseUrl, username: $username, password: $password)
                    .disabled(working)

                if feedback != .idle {
                    SheetInlineFeedbackView(
                        feedback: feedback,
                        onCopyDiagnostic: { model.copyDiagnosticSummary(for: "3X-UI") }
                    )
                    .transition(.opacity)
                }

                HStack(spacing: 10) {
                    Spacer()

                    Button("取消") {
                        cancelVerification()
                        if isConnected && editingCredentials {
                            restoreFields()
                            editingCredentials = false
                        } else {
                            dismiss()
                        }
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .disabled(saving)

                    Button("验证并连接", action: verifyAndConnect)
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!primaryEnabled)
                }
                .padding(.top, 2)
            }
        }
        .padding(24)
        .frame(width: Theme.connectionSheetWidth)
        .interactiveDismissDisabled(saving)
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.88),
            value: editingCredentials
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: feedback)
        .onAppear { restoreFields() }
        .onDisappear {
            cancelVerification()
            password = ""
        }
    }

    private func restoreFields() {
        baseUrl = model.settings.xuiBaseUrl
        username = model.settings.xuiUsername
        password = model.settings.xuiPassword
    }

    private func cancelVerification() {
        verificationTask?.cancel()
        verificationTask = nil
        feedback = .idle
    }

    private var connectedManagementSection: some View {
        ConnectionManagementSection(
            summary: SettingsMasking.xuiSummary(settings: model.settings),
            configuredText: "已配置面板连接",
            error: model.overview.xui?.error,
            feedback: feedback,
            onCopyDiagnostic: { model.copyDiagnosticSummary(for: "3X-UI") }
        ) {
            Button("修改地址或账号") {
                feedback = .idle
                restoreFields()
                editingCredentials = true
            }
            .buttonStyle(.borderless)
            .disabled(working)

            Button("断开", role: .destructive) {
                Task { await disconnectService() }
            }
            .buttonStyle(.borderless)
            .disabled(working)

            Spacer()

            if verificationTask != nil && !saving {
                Button("取消测试", action: cancelVerification)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
            } else {
                Button("重连测试") { verify(model.settings, saveOnSuccess: false) }
                    .buttonStyle(.bordered)
                    .disabled(working)
            }

            Button("完成") { dismiss() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(working)
        }
    }

    private func verifyAndConnect() {
        var candidate = model.settings
        candidate.xuiBaseUrl = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.xuiUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        candidate.xuiPassword = password
        candidate.xuiApiToken = ""
        candidate.xuiTwoFactor = ""

        verify(candidate, saveOnSuccess: true)
    }

    private func verify(_ candidate: AppSettings, saveOnSuccess: Bool) {
        guard !working else { return }
        feedback = .running("正在验证面板连通性…")
        verificationTask = Task {
            defer { if !Task.isCancelled { verificationTask = nil } }
            let started = ContinuousClock.now
            do {
                try await XUIClient.verifyConnection(candidate)
                try Task.checkCancellation()
                let verified = SheetVerificationFeedback.passed(since: started)
                if saveOnSuccess {
                    saving = true
                    defer { saving = false }
                    guard await model.saveSettings(candidate) else {
                        feedback = .failed("无法写入本机设置文件，请检查目录权限。")
                        return
                    }
                }
                try Task.checkCancellation()
                feedback = verified
                if saveOnSuccess {
                    try await Task.sleep(for: .milliseconds(420))
                    dismiss()
                }
            } catch {
                guard !Task.isCancelled else { return }
                feedback = .failed(XUIError.safeMessage(error))
            }
        }
    }

    private func disconnectService() async {
        guard !working else { return }
        saving = true
        feedback = .running("正在清除本机连接…")
        var cleared = model.settings
        cleared.xuiBaseUrl = ""
        cleared.xuiUsername = ""
        cleared.xuiPassword = ""
        cleared.xuiApiToken = ""
        cleared.xuiTwoFactor = ""
        let didSave = await model.saveSettings(cleared)
        saving = false
        if didSave {
            baseUrl = ""
            username = ""
            password = ""
            dismiss()
        } else {
            feedback = .failed("断开失败，无法更新本机设置文件。")
        }
    }
}
