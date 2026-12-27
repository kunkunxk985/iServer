import AppKit
import SwiftUI

/// Keep both steps in the main window. Never open a second login sheet on first launch.
struct ConnectionOnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onFinished: () -> Void

    private enum Step { case bandwagon, xui }
    @State private var step: Step = .bandwagon
    @State private var draft = AppSettings()
    @State private var saving = false
    @State private var saveFailed = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                setupContent
                    .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear { draft = model.settings }
    }

    private var setupContent: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)
                Text(step == .bandwagon ? "欢迎使用 iServer" : "连接 3X-UI")
                    .font(.system(size: 26, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(step == .bandwagon
                    ? "连接搬瓦工，查看套餐用量和服务器状态。"
                    : "连接面板即可管理客户端。你也可以稍后在设置中添加。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if step == .bandwagon {
                BandwagonConnectionSheet(
                    initialManualMode: draft.bwhReady,
                    setup: .init(draft: draft, onNext: { updated in
                        draft = updated
                        step = .xui
                    }, onSkip: complete)
                )
            } else {
                panelStep
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: step)
        .frame(width: 402)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
    }

    private var panelStep: some View {
        VStack(spacing: 20) {
            PanelConnectionFields(address: $draft.xuiBaseUrl, username: $draft.xuiUsername, password: $draft.xuiPassword)
            if saveFailed {
                StatusBanner(
                    title: "未能保存设置",
                    message: "请检查 ~/Library/Application Support/Bandwagon/ 权限后重试",
                    icon: "exclamationmark.triangle.fill",
                    tint: Theme.pillWarningText
                )
            }
            HStack {
                Button("返回") {
                    saveFailed = false
                    step = .bandwagon
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("跳过") { Task { await finish(skippedXUI: true) } }
                Button(saving ? "正在保存…" : "完成") {
                    Task { await finish(skippedXUI: false) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.xuiReady)
            }
            .controlSize(.large)
        }
        .disabled(saving)
    }

    private func finish(skippedXUI: Bool) async {
        guard !saving else { return }
        saving = true
        saveFailed = false
        var updated = draft
        if skippedXUI {
            updated.xuiBaseUrl = ""
            updated.xuiUsername = ""
            updated.xuiPassword = ""
        }
        updated.xuiApiToken = ""
        updated.xuiTwoFactor = ""
        let didSave = await model.saveSettings(updated)
        saving = false
        guard didSave else {
            saveFailed = true
            return
        }
        complete()
    }

    private func complete() {
        // AppRootView starts the main model once the shell is on screen.
        LaunchOnboarding.markCompleted()
        onFinished()
    }
}
