import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    enum ActiveModal: String, Identifiable {
        case bandwagon
        case bandwagonManual
        case xui
        var id: String { rawValue }
    }

    @State private var activeModal: ActiveModal?
    @State private var draft = AppSettings()
    @State private var saveFailed = false
    @State private var saving = false

    @AppStorage(MenuBarPreference.key) private var showMenuBar = true
    @ObservedObject private var updateCenter = AppUpdateCenter.shared

    private var isDirty: Bool { draft != model.settings }

    private var hasTopBanner: Bool {
        model.credentialAccessWarning != nil || saveFailed || (isDirty && !saving)
    }

    var body: some View {
        GeometryReader { area in
            // Constrain the rows, keeping the entire detail column scrollable.
            preferences
                .contentMargins(.horizontal, max(0, (area.size.width - 710) / 2), for: .scrollContent)
        }
        .focusedSceneValue(
            \.settingsSave,
            SettingsSaveCommand(isEnabled: isDirty && !saving, save: performSave)
        )
        .sheet(item: $activeModal) { modal in
            switch modal {
            case .bandwagon:
                BandwagonConnectionSheet(initialManualMode: false)
                    .environment(model)
            case .bandwagonManual:
                BandwagonConnectionSheet(initialManualMode: true)
                    .environment(model)
            case .xui:
                XUIConnectionSheet()
                    .environment(model)
            }
        }
        .onAppear {
            draft = model.settings
            consumePendingModal()
        }
        .onChange(of: model.pendingSettingsAction) { _, _ in
            consumePendingModal()
        }
        .onChange(of: model.settings) { _, latest in
            draft = latest
        }
        .onChange(of: draft.refreshSeconds) { _, newValue in
            guard newValue != model.settings.refreshSeconds else { return }
            performSave()
        }
        .onChange(of: draft.autoUpdate) { _, newValue in
            guard newValue != model.settings.autoUpdate else { return }
            performSave()
            AppUpdateCenter.shared.startAutomaticUpdates(enabled: newValue)
        }
    }

    private var preferences: some View {
        Form {
            if hasTopBanner { bannersSection }

            Section("连接") {
                connectionRow(
                    "搬瓦工", icon: "server.rack",
                    connected: model.settings.bwhReady,
                    error: model.overview.bwh?.error,
                    summary: SettingsMasking.bandwagonSummary(settings: model.settings, bwh: model.overview.bwh),
                    destination: .bandwagon
                )
                connectionRow(
                    "3X-UI", icon: "person.2",
                    connected: model.settings.xuiReady,
                    error: model.overview.xui?.error,
                    summary: SettingsMasking.xuiSummary(settings: model.settings),
                    destination: .xui
                )
            }

            Section("通用") {
                Picker("外观", selection: appearanceSelection) {
                    Label("跟随系统", systemImage: "circle.lefthalf.filled").tag(AppearanceMode.system)
                    Label("浅色", systemImage: "sun.max").tag(AppearanceMode.light)
                    Label("深色", systemImage: "moon").tag(AppearanceMode.dark)
                }
                .pickerStyle(.segmented)
                .disabled(saving)

                Picker("自动刷新", selection: $draft.refreshSeconds) {
                    ForEach(AppSettings.refreshChoices, id: \.self) { seconds in
                        Text(refreshLabel(seconds)).tag(seconds)
                    }
                }
                .pickerStyle(.menu)
                .disabled(saving)

                Toggle("在菜单栏显示用量", isOn: $showMenuBar)
            }

            Section {
                Toggle("自动检查并安装更新", isOn: $draft.autoUpdate)
                    .disabled(saving)
                LabeledContent {
                    if updateCenter.isBusy {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(updateButtonTitle)
                    } else if case .available = updateCenter.phase {
                        Button(updateButtonTitle) { updateCenter.checkOrInstall() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button(updateButtonTitle) { updateCenter.checkOrInstall() }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(versionLabel).textSelection(.enabled)
                        if let updateStatusLine {
                            Text(updateStatusLine)
                                .font(.callout)
                                .foregroundStyle(updateSubtitleColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } header: {
                Text("软件更新")
            } footer: {
                Text("开启自动更新后，iServer 会在安装新版本后自动重启。")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .toggleStyle(.switch)
    }

    private func consumePendingModal() {
        guard let pending = model.pendingSettingsAction else { return }
        model.pendingSettingsAction = nil
        switch pending {
        case .bandwagonLogin:
            activeModal = .bandwagon
        case .bandwagonManual:
            activeModal = .bandwagonManual
        case .xui:
            activeModal = .xui
        }
    }

    private func connectionRow(
        _ name: String, icon: String, connected: Bool, error: String?,
        summary: String, destination: ActiveModal
    ) -> some View {
        LabeledContent {
            Button(connected ? "管理…" : "连接…") {
                activeModal = destination
            }
            .accessibilityLabel(connected ? "管理 \(name)" : "连接 \(name)")
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                    Text(connected ? (error == nil ? summary : "\(summary) · 连接失败") : "未连接")
                        .font(.callout)
                        .foregroundStyle(error == nil ? Theme.secondaryText : Theme.pillDangerText)
                        .lineLimit(1)
                }
            } icon: {
                Image(systemName: icon).foregroundStyle(.tint)
            }
            .padding(.vertical, 3)
        }
    }

    private var versionLabel: String {
        if let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String, !build.isEmpty {
            return "iServer \(currentVersionString) (\(build))"
        }
        return "iServer \(currentVersionString)"
    }

    private var appearanceSelection: Binding<AppearanceMode> {
        Binding(
            get: { draft.appearance },
            set: { newValue in
                draft.appearance = newValue
                model.setAppearance(newValue)
            }
        )
    }

    private var bannersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let warning = model.credentialAccessWarning {
                StatusBanner(
                    title: "钥匙串凭据访问受限",
                    message: warning,
                    icon: "key.slash",
                    tint: Theme.pillWarningText,
                    actionTitle: "重新读取",
                    action: { Task { await model.retryCredentialRestore() } },
                    secondaryActionTitle: "复制诊断",
                    secondaryAction: { model.copyDiagnosticSummary(for: "Keychain") }
                )
            }
            if saveFailed {
                StatusBanner(
                    title: "设置未能写入 settings.json",
                    message: "请检查 ~/Library/Application Support/Bandwagon/ 权限后重试",
                    icon: "exclamationmark.triangle.fill",
                    tint: Theme.pillWarningText
                )
            } else if isDirty {
                StatusBanner(
                    title: "有未保存的更改",
                    icon: "pencil.circle.fill",
                    tint: Theme.accent,
                    trailingText: "⌘S"
                )
            }
        }
    }

    private var foundUpdateVersion: String? {
        switch updateCenter.phase {
        case .available(let update):
            return update.version
        case .downloading, .installing:
            return updateCenter.fallbackUpdate?.version
        case .idle, .checking, .upToDate, .failed:
            return nil
        }
    }

    private var updateButtonTitle: String {
        switch updateCenter.phase {
        case .available:
            return "安装并重启"
        case .checking:
            return "检查中…"
        case .downloading:
            return "下载中…"
        case .installing:
            return "安装中…"
        case .idle, .upToDate, .failed:
            return "检查更新"
        }
    }

    private var updateStatusLine: String? {
        let target = foundUpdateVersion.map { " v\($0)" } ?? ""
        switch updateCenter.phase {
        case .idle:
            return nil
        case .checking:
            return "正在检查更新…"
        case .available:
            return "发现新版本\(target)"
        case .downloading:
            return "正在下载\(target)…"
        case .installing:
            return "正在安装\(target)，完成后将重启…"
        case .upToDate:
            return "已是最新版本"
        case .failed(let message):
            return message
        }
    }

    private var currentVersionString: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        return "v\(short)"
    }

    private var updateSubtitleColor: Color {
        if foundUpdateVersion != nil {
            return Theme.pillAccentText
        }
        switch updateCenter.phase {
        case .upToDate:
            return Theme.pillSuccessText
        case .failed:
            return Theme.pillWarningText
        default:
            return Theme.secondaryText
        }
    }

    private func refreshLabel(_ seconds: Int) -> String {
        switch seconds {
        case 0: return "仅手动"
        case 60: return "1 分钟"
        case 300: return "5 分钟"
        case 900: return "15 分钟"
        case 1800: return "30 分钟"
        default: return "\(max(1, seconds / 60)) 分钟"
        }
    }

    private func performSave() {
        guard !saving else { return }
        saving = true
        Task {
            draft.xuiApiToken = ""
            draft.xuiTwoFactor = ""
            let didSave = await model.saveSettings(draft)
            saving = false
            saveFailed = !didSave
            if didSave {
                draft = model.settings
                draft.xuiTwoFactor = ""
                model.showToast("设置已保存")
            }
        }
    }
}
