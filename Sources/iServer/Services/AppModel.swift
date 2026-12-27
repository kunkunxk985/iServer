import AppKit
import Foundation
import Network
import Observation

@MainActor
@Observable
final class AppModel {
    enum PendingSettingsAction: Equatable {
        case bandwagonLogin
        case bandwagonManual
        case xui
    }

    var settings = AppSettings()
    var overview = OverviewResponse()
    /// Whether this cycle's quota is projected to hold. Computed once per refresh
    /// rather than per render, because it walks the whole history.
    var forecast: TrafficForecast?
    var xuiLoading = false
    var bwhLoading = false
    var xuiNeedsSettings = false
    var bwhNeedsSettings = false
    var loading: Bool { xuiLoading || bwhLoading }
    var error: String? { overview.xui?.error ?? overview.bwh?.error }
    /// Shown when settings.json restored but the credential bridge could not read secrets.
    var credentialAccessWarning: String?
    /// Deep-link modal request consumed by `SettingsView` (e.g. clicking「手动输入 API」on an empty/error card).
    var pendingSettingsAction: PendingSettingsAction?
    /// Three missed polls. With polling switched off the bar is much higher, so a
    /// deliberate manual-only setup does not read as broken.
    var isStale: Bool {
        guard let fetchedAt = overview.fetchedAt else { return false }
        let interval = settings.refreshSeconds
        let limit = interval > 0 ? Double(interval) * 3 : 6 * 3600
        return Date().timeIntervalSince1970 - fetchedAt > limit
    }
    var inspectedClientID: String?
    var requestedTabRawValue: String?
    var showQuickSwitcher = false
    var quickSwitcherFocused = false
    var focusClientSearchCount = 0
    var subscriptionCopyCount = 0
    var toastMessage: String?
    var clientListFilter = "全部"
    var clientListQuery = ""
    var clientListSort = "用量"
    var clientListSortAscending = false
    var searchFieldFocused = false
    var quotaFieldFocused = false
    var suppressesSubscriptionCopy: Bool {
        searchFieldFocused || quotaFieldFocused || quickSwitcherFocused
    }

    private(set) var subscriptionBases: SubscriptionBases?
    private var refreshTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var pendingLoads = 0
    private var started = false
    private var autoRefreshTask: Task<Void, Never>?
    private var transientRecoveryTask: Task<Void, Never>?
    private var networkSettleTask: Task<Void, Never>?
    private var restoreTask: Task<SettingsLoadResult, Never>?
    private var settingsRestored = false

    // Sleep/wake & network-switch recovery state
    private var systemObserversInstalled = false
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    private var lastNetworkSignature: String?
    private var lastNetworkTriggeredRefreshAt: TimeInterval = 0
    private var transientRetryAttempt = 0
    nonisolated private static let transientBackoffScheduleSeconds: [Double] = [2.0, 5.0, 12.0, 28.0]

    func restoreSettings() async {
        guard !settingsRestored else { return }
        if restoreTask == nil {
            restoreTask = Task.detached(priority: .userInitiated) { SettingsStore.load() }
        }
        guard let restoreTask else { return }
        let loaded = await restoreTask.value
        settings = loaded.settings
        credentialAccessWarning = loaded.credentialAccessWarning
        if let warning = loaded.credentialAccessWarning {
            _ = ConnectionDiagnostics.record(
                service: "Keychain",
                stage: "钥匙串凭据读取",
                route: "/local/keychain/credentials.v3",
                httpCode: nil,
                error: NSError(domain: "KeychainCredentialStore", code: -1, userInfo: [NSLocalizedDescriptionKey: warning])
            )
        }
        settingsRestored = true
        self.restoreTask = nil
    }

    /// Re-attempts reading `settings.json` + Keychain helper after the user approves a macOS Keychain prompt.
    func retryCredentialRestore() async {
        let loaded = await Task.detached(priority: .userInitiated) { SettingsStore.load() }.value
        settings = loaded.settings
        credentialAccessWarning = loaded.credentialAccessWarning
        if loaded.credentialAccessWarning == nil {
            ConnectionDiagnostics.clear(for: "Keychain")
            showToast("已重新加载钥匙串凭据")
            await load()
            startAutoRefresh()
        } else {
            showToast("仍无法读取钥匙串，请检查系统授权")
        }
    }

    /// Launch sequence, safe to call from every scene that may appear first.
    func start() async {
        guard !started else { return }
        started = true
        await restoreSettings()
        installSystemRecoveryMonitors()
        let cachedTask = Task.detached(priority: .utility) { OverviewCacheStore.load() }
        if let cached = await cachedTask.value {
            overview = cached
            await recomputeForecastFromOverview()
        }
        await load()
        startAutoRefresh()
    }

    // MARK: - Sleep/Wake & Wi-Fi / Proxy Switch Auto-Recovery

    /// Computes exponential backoff seconds for transient wake/network-switch recovery.
    nonisolated static func transientRetryDelay(forAttempt attempt: Int) -> Double? {
        guard attempt >= 0, attempt < transientBackoffScheduleSeconds.count else { return nil }
        return transientBackoffScheduleSeconds[attempt]
    }

    private func installSystemRecoveryMonitors() {
        guard !systemObserversInstalled else { return }
        systemObserversInstalled = true

        let center = NSWorkspace.shared.notificationCenter
        sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWillSleep()
            }
        }
        wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemDidWake()
            }
        }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            let interfaces = path.availableInterfaces.map(\.name).sorted().joined(separator: ",")
            let sig = "\(satisfied ? "up" : "down"):\(interfaces)"
            Task { @MainActor [weak self] in
                self?.handleNetworkPathChange(satisfied: satisfied, signature: sig)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.kun.bandwagon.network-recovery", qos: .utility))
        pathMonitor = monitor
    }

    private func handleSystemWillSleep() {
        // Cancel wedged pre-sleep network tasks so wake starts clean instead of waiting on dead TCP sockets.
        transientRecoveryTask?.cancel()
        transientRecoveryTask = nil
        networkSettleTask?.cancel()
        networkSettleTask = nil
    }

    private func handleSystemDidWake() {
        guard settingsRestored, settings.bwhReady || settings.xuiReady else { return }
        transientRetryAttempt = 0
        scheduleSettledNetworkRefresh(afterSeconds: 1.8)
    }

    private func handleNetworkPathChange(satisfied: Bool, signature: String) {
        let previous = lastNetworkSignature
        lastNetworkSignature = signature
        guard previous != nil, previous != signature else { return }
        guard satisfied, settingsRestored, settings.bwhReady || settings.xuiReady else {
            if !satisfied {
                transientRecoveryTask?.cancel()
                transientRecoveryTask = nil
            }
            return
        }
        // Only trigger an automatic reconnect on interface/path recovery if we had a stale snapshot or an error,
        // and enforce an 8s cooldown so a flapping proxy interface can never spin in a tight request loop.
        let now = Date().timeIntervalSince1970
        let needsRecovery = (error != nil && !(bwhNeedsSettings && xuiNeedsSettings)) || isStale || overview.fetchedAt == nil
        guard needsRecovery, now - lastNetworkTriggeredRefreshAt >= 8.0 else { return }
        lastNetworkTriggeredRefreshAt = now
        transientRetryAttempt = 0
        scheduleSettledNetworkRefresh(afterSeconds: 1.5)
    }

    private func scheduleSettledNetworkRefresh(afterSeconds delay: Double) {
        networkSettleTask?.cancel()
        transientRecoveryTask?.cancel()
        networkSettleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            if !self.loading {
                await self.load()
            }
            self.startAutoRefresh()
        }
    }

    /// Schedules a bounded exponential-backoff retry (`2s → 5s → 12s → 28s`, max 4 rounds)
    /// when a refresh fails due to a transient transport error (never for credential/auth failures).
    private func evaluateTransientRecoveryAfterRefresh(hadTransientFailure: Bool) {
        guard started else { return }
        if !hadTransientFailure {
            transientRetryAttempt = 0
            transientRecoveryTask?.cancel()
            transientRecoveryTask = nil
            return
        }
        guard transientRecoveryTask == nil,
              let delay = Self.transientRetryDelay(forAttempt: transientRetryAttempt) else {
            return
        }
        transientRetryAttempt += 1
        transientRecoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.transientRecoveryTask = nil
            guard self.settings.bwhReady || self.settings.xuiReady else { return }
            if !self.loading {
                await self.runSingleRefreshPass()
            }
        }
    }

    // MARK: - Polling & Refresh

    func startAutoRefresh() {
        guard settingsRestored, autoRefreshTask == nil else { return }
        autoRefreshTask = Task { [weak self] in
            var consecutiveFailures = 0
            while !Task.isCancelled {
                guard let self else { return }
                guard self.settings.bwhReady || self.settings.xuiReady else { return }
                let seconds = self.settings.refreshSeconds
                guard seconds > 0 else { return }
                let delay: Double
                if consecutiveFailures > 0 {
                    let backoff = Double(seconds) * pow(1.5, Double(min(consecutiveFailures, 4)))
                    delay = min(max(Double(seconds), backoff), 300)
                } else {
                    delay = Double(seconds)
                }
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                if self.loading { continue }
                await self.load()
                if self.error != nil {
                    consecutiveFailures += 1
                } else {
                    consecutiveFailures = 0
                }
            }
        }
    }

    func stopAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        transientRecoveryTask?.cancel()
        transientRecoveryTask = nil
    }

    func refreshIfStale(olderThan seconds: Double = 60) async {
        guard settingsRestored else { return }
        guard let fetchedAt = overview.fetchedAt else {
            await load()
            return
        }
        guard Date().timeIntervalSince1970 - fetchedAt >= seconds else { return }
        await load()
    }

    func load() async {
        // Explicit load resets the transient retry ladder so manual ⌘R / "重试" gets fresh backoff budget.
        transientRecoveryTask?.cancel()
        transientRecoveryTask = nil
        transientRetryAttempt = 0
        await runSingleRefreshPass()
    }

    private func runSingleRefreshPass() async {
        pendingLoads += 1
        if let current = refreshTask {
            await current.value
        }
        await drainPendingLoads()
    }

    private func drainPendingLoads() async {
        guard refreshTask == nil else { return }
        while pendingLoads > 0 {
            pendingLoads = 0
            let snapshot = settings
            xuiLoading = snapshot.xuiReady
            bwhLoading = snapshot.bwhReady
            let task = Task { await self.refresh(snapshot) }
            refreshTask = task
            await task.value
            if refreshTask == task {
                refreshTask = nil
            }
        }
    }

    // MARK: - Diagnostics & Navigation Helpers

    func requestSettingsModal(_ action: PendingSettingsAction) {
        pendingSettingsAction = action
        requestedTabRawValue = "settings"
    }

    var currentRedactionSecrets: [String] {
        [
            settings.bwhVeid,
            settings.bwhApiKey,
            settings.bwhApiBase,
            settings.xuiBaseUrl,
            settings.xuiUsername,
            settings.xuiPassword,
            settings.xuiApiToken,
            overview.bwh?.ip ?? "",
            overview.bwh?.hostname ?? "",
        ].filter { !$0.isEmpty }
    }

    @discardableResult
    func copyDiagnosticSummary(for service: String, record overrideRecord: ConnectionDiagnosticRecord? = nil) -> String {
        let entry = overrideRecord
            ?? ConnectionDiagnostics.latest(for: service)
            ?? ConnectionDiagnosticRecord(
                service: service,
                appVersion: ConnectionDiagnostics.currentAppVersionLabel,
                stage: "状态快照",
                route: "/",
                httpStatus: "未捕获异常响应",
                proxyStatus: ConnectionDiagnostics.detectProxyStatus()
            )
        let text = entry.formattedSummary(extraSecrets: currentRedactionSecrets)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("已复制脱敏诊断摘要")
        return text
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    @discardableResult
    func copyClientSubscription(_ client: Client, format: SubscriptionLink.Format = .standard) async -> Bool {
        do {
            let links = try await subscriptionLinks(for: client)
            guard let matched = links.first(where: { $0.format == format }) ?? links.first else {
                showToast("该客户端暂无可用订阅链接")
                return false
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(matched.url, forType: .string)
            if inspectedClientID == client.id {
                subscriptionCopyCount += 1
            }
            let formatLabel = matched.format == .clash ? "Clash " : ""
            showToast("已复制「\(client.name)」的 \(formatLabel)订阅链接")
            return true
        } catch {
            showToast("读取订阅链接失败")
            return false
        }
    }

    @discardableResult
    func copyInspectedSubscriptionLink() async -> Bool {
        guard !suppressesSubscriptionCopy else { return false }
        guard let id = inspectedClientID,
              let client = overview.xui?.clients?.first(where: { $0.id == id }) else { return false }
        return await copyClientSubscription(client, format: .standard)
    }

    private func refresh(_ snapshot: AppSettings) async {
        if !snapshot.xuiReady { overview.xui = nil }
        if !snapshot.bwhReady { overview.bwh = nil; overview.bwhHistory = nil; forecast = nil }
        async let xuiTransient: Bool = refreshXUI(snapshot)
        async let bwhTransient: Bool = refreshBWH(snapshot)
        let (xTransient, bTransient) = await (xuiTransient, bwhTransient)
        if !settings.xuiTwoFactor.isEmpty {
            settings.xuiTwoFactor = ""
        }
        let bwhFresh = !snapshot.bwhReady || overview.bwh?.error == nil
        let xuiFresh = !snapshot.xuiReady || overview.xui?.error == nil
        if (snapshot.bwhReady || snapshot.xuiReady), bwhFresh, xuiFresh {
            overview.fetchedAt = Date().timeIntervalSince1970
            let toCache = overview
            Task.detached(priority: .utility) {
                _ = OverviewCacheStore.save(toCache)
            }
        }
        evaluateTransientRecoveryAfterRefresh(hadTransientFailure: xTransient || bTransient)
    }

    private static func isTransientNetworkError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        return [
            NSURLErrorTimedOut,
            NSURLErrorCannotConnectToHost,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorNotConnectedToInternet,
            NSURLErrorCannotFindHost,
            NSURLErrorDNSLookupFailed,
        ].contains(nsError.code)
    }

    private func refreshXUI(_ snapshot: AppSettings) async -> Bool {
        xuiNeedsSettings = false
        guard snapshot.xuiReady else { return false }
        defer { xuiLoading = false }
        do {
            overview.xui = try await XUIClient.fetch(snapshot)
            return false
        } catch {
            if overview.xui == nil { overview.xui = XUIOverview(configured: true) }
            overview.xui?.error = XUIError.safeMessage(error)
            xuiNeedsSettings = XUIError.needsSettings(error)
            return !xuiNeedsSettings && Self.isTransientNetworkError(error)
        }
    }

    private func recomputeForecastFromOverview() async {
        guard let bwh = overview.bwh, let history = overview.bwhHistory else {
            forecast = nil
            return
        }
        forecast = await Task.detached(priority: .utility) {
            TrafficForecast.make(
                points: history,
                usedBytes: bwh.usedBytes,
                quotaBytes: bwh.quotaBytes,
                resetAt: bwh.resetAt
            )
        }.value
    }

    private func refreshBWH(_ snapshot: AppSettings) async -> Bool {
        bwhNeedsSettings = false
        guard snapshot.bwhReady else { return false }
        defer { bwhLoading = false }
        do {
            let (bwh, history) = try await BWHClient.fetch(snapshot)
            overview.bwh = bwh
            overview.bwhHistory = history
            let forecast = await Task.detached(priority: .utility) {
                TrafficForecast.make(
                    points: history,
                    usedBytes: bwh.usedBytes,
                    quotaBytes: bwh.quotaBytes,
                    resetAt: bwh.resetAt
                )
            }.value
            self.forecast = forecast
            return false
        } catch {
            if overview.bwh == nil { overview.bwh = BWHOverview(configured: true) }
            var message = BWHError.safeMessage(error)
            var hitFakeIP = false
            if ProxyDiagnosis.isConnectivityFailure(error) {
                let apiBase = snapshot.bwhApiBase
                let hint = await Task.detached(priority: .utility) {
                    ProxyDiagnosis.explain(error: error, apiBase: apiBase)
                }.value
                if let hint {
                    message = hint
                    hitFakeIP = true
                }
            }
            if hitFakeIP {
                _ = ConnectionDiagnostics.record(
                    service: "Bandwagon",
                    stage: "KiwiVM 代理连通性诊断",
                    route: "/v1/getServiceInfo",
                    httpCode: nil,
                    error: error,
                    viaFakeIP: true
                )
            }
            overview.bwh?.error = message
            bwhNeedsSettings = BWHError.needsSettings(error)
            return !bwhNeedsSettings && Self.isTransientNetworkError(error)
        }
    }

    // MARK: - Client actions

    func updateClient(_ client: Client, changes: ClientChanges) async throws {
        if let refreshTask { await refreshTask.value }
        try await XUIClient.updateClient(settings, client: client, changes: changes)
        await load()
    }

    func resetTraffic(_ client: Client) async throws {
        if let refreshTask { await refreshTask.value }
        try await XUIClient.resetTraffic(settings, client: client)
        await load()
    }

    func subscriptionLinks(for client: Client) async throws -> [SubscriptionLink] {
        guard let subId = client.subId, !subId.isEmpty else { return [] }
        if subscriptionBases == nil {
            subscriptionBases = try await XUIClient.subscriptionBases(settings)
        }
        guard let bases = subscriptionBases else { return [] }
        return [
            bases.standard.map { SubscriptionLink(format: .standard, url: $0 + subId) },
            bases.clash.map { SubscriptionLink(format: .clash, url: $0 + subId) },
        ].compactMap { $0 }
    }

    func saveSettings(_ newValue: AppSettings) async -> Bool {
        if let refreshTask { await refreshTask.value }
        let previous = settings
        settings = newValue
        let persistence = Task.detached(priority: .userInitiated) { SettingsStore.save(newValue) }
        guard await persistence.value else {
            settings = previous
            return false
        }
        credentialAccessWarning = nil
        overview = OverviewResponse()
        subscriptionBases = nil
        // When setup finishes, entering the shell starts the first refresh.
        guard started else { return true }
        stopAutoRefresh()
        await load()
        startAutoRefresh()
        return true
    }

    func setAppearance(_ mode: AppearanceMode) {
        guard settings.appearance != mode else { return }
        settings.appearance = mode
        guard settingsRestored else { return }
        Task.detached(priority: .utility) {
            _ = SettingsStore.saveAppearance(mode)
        }
    }
}
