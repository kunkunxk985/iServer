import Foundation

@main
struct UICompositionRegression {
    static func main() throws {
        let theme = try source("Sources/iServer/Views/DesignSystem/Theme.swift")
        let sharedComponents = try source("Sources/iServer/Views/DesignSystem/SharedComponents.swift")
        let statusViews = try source("Sources/iServer/Views/Components/StatusViews.swift")
        let modelPresentation = try source("Sources/iServer/Views/DesignSystem/ModelPresentation.swift")
        let settings = try source("Sources/iServer/Views/Pages/SettingsView.swift")
        let settingsMasking = try source("Sources/iServer/Views/Pages/Settings/SettingsMasking.swift")
        let flatSheetField = try source("Sources/iServer/Views/Pages/Settings/FlatSheetField.swift")
        let bwhWebAuth = try source("Sources/iServer/Views/Pages/Settings/BandwagonWebAuthCoordinator.swift")
        let loginPage = try source("Sources/iServer/Views/Pages/Settings/BandwagonLoginPage.swift")
        let verificationSheet = try source("Sources/iServer/Views/Pages/Settings/BandwagonVerificationSheet.swift")
        let csvParser = try source("Sources/iServer/Models/BandwagonCSVExportParser.swift")
        let diagnostics = try source("Sources/iServer/Models/ConnectionDiagnostics.swift")
        let bwhSheet = try source("Sources/iServer/Views/Pages/Settings/BandwagonConnectionSheet.swift")
        let xuiSheet = try source("Sources/iServer/Views/Pages/Settings/XUIConnectionSheet.swift")
        let allSettingsSources = [
            settings,
            settingsMasking,
            flatSheetField,
            bwhWebAuth,
            bwhSheet,
            xuiSheet,
        ].joined(separator: "\n")

        let overview = try source("Sources/iServer/Views/Pages/OverviewView.swift")
        let clients = try source("Sources/iServer/Views/Pages/ClientsView.swift")
        let contentView = try source("Sources/iServer/Views/Shell/ContentView.swift")
        let statusButton = try source("Sources/iServer/Views/Shell/ServiceStatusButton.swift")
        let quickSwitcher = try source("Sources/iServer/Views/Shell/QuickSwitcherView.swift")
        let chrome = try source("Sources/iServer/Views/Shell/WindowChrome.swift")
        let settingsStore = try source("Sources/iServer/Services/SettingsStore.swift")
        let app = try source("Sources/iServer/IServerApp.swift")
        let appRoot = try source("Sources/iServer/Views/Shell/AppRootView.swift")
        let onboarding = try source("Sources/iServer/Views/Pages/ConnectionOnboardingView.swift")
        let launchOnboarding = try source("Sources/iServer/Services/LaunchOnboarding.swift")
        let updateCenter = try source("Sources/iServer/Services/AppUpdateInstaller.swift")
        let packageApp = try source("scripts/package-app.sh")
        let connectionFields = try source("Sources/iServer/Views/Components/ConnectionFields.swift")
        let appModel = try source("Sources/iServer/Services/AppModel.swift")

        // Platform ownership is the invariant. Button geometry, materials, fonts and
        // shadows vary with macOS and user preferences and have no pixel golden.
        let nativeShell = [app, appRoot, contentView, chrome].joined(separator: "\n")
        for unsupported in [".hiddenTitleBar", "standardWindowButton(", "titlebarAppearsTransparent",
                            "titlebarSeparatorStyle", "window.toolbar =", ".fullSizeContentView"] {
            require(!nativeShell.contains(unsupported), "Window chrome must belong to AppKit: \(unsupported)")
        }
        require(
            contentView.contains("NavigationSplitView(") && contentView.contains(".listStyle(.sidebar)") &&
            contentView.contains(".toolbar {") && contentView.contains(".navigationTitle(") &&
            !contentView.contains(".ignoresSafeArea") && !appRoot.contains("toolbarBackgroundVisibility"),
            "Native split navigation and toolbar must respect the title bar safe area"
        )
        require(
            contentView.contains(".toolbarBackgroundVisibility(.hidden, for: .windowToolbar)") &&
            contentView.contains(".clipped()") && settings.contains("for: .scrollContent") &&
            !settings.contains(".frame(maxWidth: 710)") &&
            clients.contains("alternatesRowBackgrounds: false") && clients.contains("clientTable(rows)"),
            "Keep the toolbar clear and constrain form content without shrinking the scroll surface"
        )
        require(
            statusButton.contains(".popover(") && statusButton.contains("model.copyDiagnosticSummary") &&
            contentView.contains("QuickSwitcherView(") && quickSwitcher.contains(".onKeyPress(.escape)") &&
            app.contains("keyboardShortcut(\"k\"") && app.contains("keyboardShortcut(\"f\""),
            "Status, diagnostics, quick jump and client search must remain discoverable"
        )
        require(
            theme.contains("Color.accentColor") && !theme.contains(".custom(") &&
            !packageApp.contains("fetch-fonts.sh") && !packageApp.contains("Resources/Fonts") &&
            sharedComponents.contains(".monospacedDigit()"),
            "Use the system font, numeric alignment and accent, including in the shipped app"
        )
        require(
            settings.contains(".formStyle(.grouped)") && settings.contains(".toggleStyle(.switch)") &&
            settings.contains(".sheet(item: $activeModal)") && settings.contains(".pickerStyle(.menu)") &&
            !settings.contains(".menuIndicator(.hidden)"),
            "Use grouped preferences, standard controls and native connection sheets"
        )
        require(
            settings.contains(#""Bandwagon", icon:"#) && settings.contains(#""3X-UI", icon:"#) &&
            settings.contains(#""已连接" : "未连接""#) && settings.contains(#""管理" : "连接""#) &&
            !settings.contains("SettingsMasking.") && !settings.contains("bwhVeid") &&
            !settings.contains("xuiBaseUrl") &&
            bwhSheet.contains("SettingsMasking.bandwagonSummary") && xuiSheet.contains("SettingsMasking.xuiSummary"),
            "Show only connection state and action in Settings, keeping masked identifiers inside management sheets"
        )

        // 4. Header-mapped CSV extraction, Email 2FA timeout pause/resume, sleep/wake recovery, and sanitized diagnostics
        require(
            bwhWebAuth.contains("WKWebsiteDataStore.nonPersistent()") &&
            bwhWebAuth.contains("view === webView") &&
            bwhWebAuth.contains("pageTask?.cancel()") &&
            bwhWebAuth.contains("func destroySession()") &&
            bwhWebAuth.contains("credentials = nil") &&
            bwhWebAuth.contains("services.removeAll()") &&
            bwhWebAuth.contains("case verificationRequired") &&
            bwhWebAuth.contains("if isTimeoutPaused { armTimeout() }") &&
            bwhWebAuth.contains("case choosingHost") &&
            bwhSheet.contains(".sheet(isPresented: verificationPresented)") &&
            bwhSheet.contains("BandwagonVerificationSheet(login: webAuth, view: view") &&
            bwhSheet.contains("BWHClient.verifyConnection") &&
            verificationSheet.contains("NSViewRepresentable") && verificationSheet.contains("WKWebView") &&
            verificationSheet.contains(".textContentType(.oneTimeCode)") &&
            verificationSheet.contains("login.submitCode(&input)") &&
            verificationSheet.contains(".glassEffect(.regular") &&
            verificationSheet.contains(".buttonStyle(.glassProminent)") &&
            loginPage.contains("one-time-code") && loginPage.contains("device verification") &&
            loginPage.contains("getClientRects()") && loginPage.contains("mode: 'same-origin'") &&
            bwhWebAuth.contains("BandwagonCSVExportParser.parse") &&
            bwhWebAuth.contains("\"/services\"") &&
            bwhWebAuth.contains("\"/clientarea.php?action=products\"") &&
            !bwhWebAuth.contains("clientarea.php?action=services") &&
            !bwhWebAuth.contains("cols[4]") &&
            csvParser.contains("requiredColumns = [\"VEID\", \"IS_TERMINATED\", \"API_KEY\"]") &&
            csvParser.contains("case active([BandwagonService])") &&
            csvParser.contains("case unexpectedHeader") &&
            diagnostics.contains("static func redact(") &&
            appModel.contains("NSWorkspace.didWakeNotification") &&
            appModel.contains("NWPathMonitor") &&
            appModel.contains("transientBackoffScheduleSeconds") &&
            flatSheetField.contains("复制诊断摘要") &&
            statusViews.contains("复制诊断摘要") &&
            bwhSheet.contains("label: \"邮箱\"") &&
            bwhSheet.contains("label: \"密码\"") &&
            bwhSheet.contains("API 密钥") &&
            bwhSheet.contains("label: \"VEID\"") &&
            bwhSheet.contains("label: \"API Key\"") &&
            bwhSheet.contains("label: \"API 地址\"") &&
            bwhSheet.contains("Button(\"取消\"") &&
            bwhSheet.contains("重连测试") &&
            bwhSheet.contains("断开") &&
            connectionFields.contains("label: \"面板地址\"") &&
            connectionFields.contains("label: \"用户名\"") &&
            connectionFields.contains("label: \"密码\"") &&
            xuiSheet.contains("Button(\"取消\"") &&
            xuiSheet.contains("Button(\"验证并连接\"") &&
            !allSettingsSources.contains("$draft.xuiApiToken") &&
            !allSettingsSources.contains("$draft.xuiTwoFactor"),
            "Bandwagon web auth must use header-mapped CSV parsing, pause/resume timeouts on Email 2FA, recover across sleep/wake & network changes, and offer sanitized diagnostic copy"
        )

        require(
            !overview.contains("action: {},") && !clients.contains("action: {},"),
            "Loading states must not create empty action buttons"
        )
        require(
            overview.contains("@Binding var selectedTab: ContentView.Tab") &&
            overview.contains("selectedTab = .settings") &&
            contentView.contains("OverviewView(selectedTab: $tab)"),
            "Overview authentication errors must navigate to Settings"
        )
        require(
            overview.contains("model.xuiNeedsSettings") &&
            clients.contains("model.xuiNeedsSettings"),
            "Overview and Clients must route typed XUI authentication failures to Settings"
        )

        let vps = try source("Sources/iServer/Views/Pages/VPSView.swift")
        require(
            vps.contains("@Binding var selectedTab: ContentView.Tab") &&
            contentView.contains("VPSView(selectedTab: $tab)") &&
            overview.contains("model.bwhNeedsSettings") &&
            vps.contains("model.bwhNeedsSettings") &&
            overview.contains("!model.settings.bwhReady") &&
            vps.contains("!model.settings.bwhReady") &&
            vps.contains("钥匙串凭据访问受限"),
            "Bandwagon authentication, Keychain warning, and unconfigured states must offer recovery actions"
        )

        let summary = try source("Sources/iServer/Views/Components/QuotaSummary.swift")
        let detail = try source("Sources/iServer/Views/Pages/ClientDetailSheet.swift")
        let subscription = try source("Sources/iServer/Views/Pages/ClientSubscriptionView.swift")
        let editor = try source("Sources/iServer/Views/Pages/ClientLimitsEditor.swift")
        let skeleton = try source("Sources/iServer/Views/DesignSystem/LoadingSkeleton.swift")
        require(
            overview.contains("QuotaSummary()") && vps.contains("QuotaSummary()") &&
            summary.contains("UsageRing.color(for: progress, forecast:") &&
            summary.contains("ForecastStrip(") && summary.contains("剩余流量") &&
            overview.contains("MiniTrafficCard(") && overview.contains("TopClientRow(") &&
            vps.contains("TrafficHistoryChart(") && vps.contains("specItems") &&
            !skeleton.contains(".repeatForever("),
            "Both pages share quota semantics, without an animation loop in placeholders"
        )
        require(
            clients.contains("Table(rows, selection:") && clients.contains("sortOrder:") &&
            clients.contains(".searchable(") && clients.contains(".searchFocused(") &&
            clients.contains(".contextMenu(forSelectionType:") && clients.contains("primaryAction:") &&
            clients.contains(".pickerStyle(.segmented)") && clients.contains("model.clientList.visible(") &&
            detail.contains("model.clientList.visible(") &&
            !clients.contains("ClientColumnLayout"),
            "Native table supports selection, sorting, filters and shared visible order for details"
        )
        require(
            contentView.contains(".sheet(isPresented: showingClient)") &&
            detail.contains(".alert(") && detail.contains("role: .cancel") &&
            detail.contains("action.destructive ? .destructive") && detail.contains("askToggle(") &&
            detail.contains("askReset(") && detail.contains("askSave(") &&
            detail.contains(".keyboardShortcut(.cancelAction)") && detail.contains("stepClient(-1)") &&
            detail.contains("stepClient(1)") && subscription.contains("QRCodeView.exportImage") &&
            detail.contains("ClientLimitsEditor(") && editor.contains("model.quotaFieldFocused = focused"),
            "A system detail sheet preserves confirmation, navigation and QR export"
        )

        let trafficChart = try source("Sources/iServer/Views/Components/TrafficHistoryChart.swift")
        require(
            trafficChart.contains(".pickerStyle(.segmented)") &&
            trafficChart.components(separatedBy: "series: .value(\"方向\", \"下载\")").count >= 3 &&
            trafficChart.components(separatedBy: "series: .value(\"方向\", \"上传\")").count >= 3,
            "Area and line charts must keep the two traffic directions in separate series"
        )
        require(
            trafficChart.contains("AreaMark(") &&
            trafficChart.contains("xAxisLabels(proxy: proxy, geometry: geometry)") &&
            trafficChart.contains("frame.origin.x + x") &&
            trafficChart.contains("bytes > 0") &&
            trafficChart.contains(".padding(.trailing, 10)"),
            "Traffic chart must retain shaded data, omit overlapping baseline 0 label, and position x-axis labels cleanly"
        )
        require(
            trafficChart.contains(".foregroundStyle(Theme.downloadArea)") &&
            trafficChart.contains(".foregroundStyle(Theme.uploadArea)") &&
            !trafficChart.contains("Theme.altitudeArea") &&
            theme.contains("static let downloadArea") &&
            theme.contains("static let uploadArea"),
            "Each chart direction fills with its own series colour"
        )

        let components = try source("Sources/iServer/Views/Components/Components.swift")
        let usageColor = try source("Sources/iServer/Views/DesignSystem/UsageColor.swift")
        require(
            components.contains("struct UsageBar: View") &&
            components.contains("struct StatusPill: View") &&
            components.contains("struct InfoCell: View") &&
            components.contains(".monospacedDigit()"),
            "Shared monitoring components must exist with tabular monospacedDigit figures"
        )
        require(
            usageColor.contains("fraction >= UsageThreshold.critical") &&
            usageColor.contains("fraction >= UsageThreshold.warn") &&
            !usageColor.contains("fraction >= 0.9") &&
            !usageColor.contains("fraction >= 0.7"),
            "Utilisation colour must read the shared thresholds instead of its own literals"
        )
        require(
            clients.contains("复制 \\(client.name) 的邮箱") && overview.contains("复制 \\(client.name) 的邮箱") &&
            overview.contains(".focused($copyFocused)") && clients.contains(".buttonStyle(.borderless)"),
            "Copy buttons name the client and also work without hovering"
        )

        let miniTraffic = try source("Sources/iServer/Views/Components/MiniTrafficCard.swift")
        let chartData = try source("Sources/iServer/Models/TrafficChartData.swift")
        require(
            miniTraffic.contains("let buckets: [DailyBucket]") && overview.contains("model.recentDays") &&
            trafficChart.contains("sampleCache.buckets(for: points, range: range)") &&
            chartData.contains("TrafficChartData.trimmed(") &&
            appModel.contains("TrafficChartData.recentDays(from: history)") && summary.contains("model.todayTotalBytes") &&
            trafficChart.contains("@State private var sampleCache = TrafficSampleCache()"),
            "Mini card must reuse the precomputed week and trend chart must cache its ranges"
        )
        require(
            modelPresentation.contains("var healthTone: PillTone") &&
            overview.contains("StatusPill(title: bwh.healthLabel, tone: bwh.healthTone)") &&
            vps.contains("bwh.healthTone"),
            "Server health must come from the panel status on both pages"
        )
        require(
            app.contains("model.startAutoRefresh()") &&
            app.contains("model.refreshIfStale()") &&
            app.contains("model.stopAutoRefresh()") &&
            app.contains("keyboardShortcut(\"r\", modifiers: .command)") &&
            appRoot.contains(".task { await model.start() }"),
            "The app must poll on a timer, top up on activation, expose a refresh shortcut, and start from the shell"
        )
        require(
            settings.contains("AppSettings.refreshChoices") &&
            settings.contains("$draft.refreshSeconds") &&
            settings.contains("onChange(of: draft.refreshSeconds)") &&
            settings.contains("private var isDirty: Bool { draft != model.settings }") &&
            settings.contains("performSave"),
            "Preference changes persist through performSave without a global save bar"
        )
        require(
            app.contains("AppRootView()") &&
            appRoot.contains("ConnectionOnboardingView") &&
            appRoot.contains("LaunchOnboarding.shouldShowWizard") &&
            bwhSheet.contains("稍后设置") &&
            launchOnboarding.contains("BandwagonHasLaunchedBefore") &&
            clients.contains("model.pendingSettingsAction = .xui"),
            "First launch must use a one-time full-screen wizard; Clients must nudge unconfigured panel to Settings"
        )

        require(
            settings.contains(".pickerStyle(.segmented)") && settings.contains("model.setAppearance") &&
            settingsStore.contains("var appearance = AppearanceMode.system") &&
            appModel.contains("func setAppearance(_ mode: AppearanceMode)") &&
            appRoot.contains(".modifier(WindowAppearance(mode: model.settings.appearance))") &&
            chrome.contains(".preferredColorScheme(scheme)") && chrome.contains("case .system: return nil") &&
            !chrome.contains("AppleInterfaceStyle") && !chrome.contains("window.appearance ="),
            "Light, dark and live system appearance must remain available"
        )
        require(
            contentView.contains("accessibilityReduceMotion") && bwhSheet.contains("accessibilityReduceMotion") &&
            xuiSheet.contains("accessibilityReduceMotion") && trafficChart.contains("accessibilityReduceMotion") &&
            sharedComponents.contains("accessibilityReduceMotion"),
            "Custom transitions honor Reduce Motion"
        )
        require(
            appRoot.contains("AppUpdateCenter.shared.startAutomaticUpdates(enabled: model.settings.autoUpdate)") &&
            settings.contains("Toggle(\"自动检查并安装更新\", isOn: $draft.autoUpdate)") &&
            settings.contains("onChange(of: draft.autoUpdate)") &&
            settings.contains("Text(versionLabel).textSelection(.enabled)") &&
            settings.contains("foundUpdateVersion.map") &&
            settings.contains("正在下载") && settings.contains("正在安装") &&
            settings.contains("return updateCenter.fallbackUpdate?.version") &&
            updateCenter.contains("func startAutomaticUpdates(enabled: Bool)"),
            "Automatic and manual in-app updates remain wired inside Preferences without an isolated Advanced block"
        )

        let romanField = try source("Sources/iServer/Views/Components/RomanCredentialField.swift")
        require(
            flatSheetField.contains("RomanCredentialField(") &&
            flatSheetField.contains("GlassEffectContainer(") && flatSheetField.contains("GlassFieldFocus(") &&
            flatSheetField.contains(".focused($focused)") && romanField.contains("field.isEnabled = context.environment.isEnabled") &&
            romanField.contains("NSSecureTextField(") && romanField.contains("RomanInputPolicy.apply(to: field)"),
            "Credentials retain Roman input, visible glass focus and native secure password controls"
        )
        require(
            onboarding.contains("BandwagonConnectionSheet(onSetupComplete: complete)") &&
            !onboarding.contains("PanelConnectionFields(") &&
            xuiSheet.contains("PanelConnectionFields(") && bwhSheet.contains("账号登录") &&
            bwhSheet.contains("API 密钥") && bwhSheet.contains("webAuth.cancelVerification()") &&
            onboarding.contains("LaunchOnboarding.markCompleted()") &&
            bwhSheet.contains("let didSave = await model.saveSettings(candidate)") &&
            bwhSheet.contains("guard didSave else") && bwhSheet.contains("onSetupComplete()"),
            "First connection saves before entering the overview, with optional 3X-UI in Settings"
        )

        require(
            xuiSheet.contains("verify(model.settings, saveOnSuccess: false)") &&
            xuiSheet.contains("try await XUIClient.verifyConnection(candidate)") &&
            xuiSheet.contains("if saveOnSuccess {") && xuiSheet.contains("verificationTask?.cancel()") &&
            xuiSheet.contains("restoreFields()") && xuiSheet.contains("try Task.checkCancellation()") &&
            clients.contains("ServiceFailureBanner(") &&
            subscription.contains("model.inspectedLinkFormat = format") &&
            appModel.contains("copyClientSubscription(client, format: inspectedLinkFormat, to: pasteboard)"),
            "reconnect must use saved credentials, stale rows stay visible and copying respects the selected format"
        )

        print("PASS native UI composition and integration contracts")
    }

    private static func source(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            print("FAIL \(message)")
            exit(1)
        }
    }
}
