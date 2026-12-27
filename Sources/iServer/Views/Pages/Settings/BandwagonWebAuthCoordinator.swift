import Combine
import Foundation
import SwiftUI
import WebKit

/// Ephemeral, non-persistent background `WKWebView` coordinator that signs into
/// BandwagonHost's official Client Area, inspects `/services` (and legacy
/// `clientarea.php?action=products`), parses `(VEID, api_key)` by header name via
/// `BandwagonCSVExportParser` (or falls back to KiwiVM `main-exec.php?mode=api`),
/// pauses/resumes timeouts cleanly across Email/TOTP 2FA & CAPTCHA challenges,
/// records sanitized diagnostics on failure, and immediately purges all cookies,
/// DOM state, and transient secrets.
@MainActor
final class BandwagonWebAuthCoordinator: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum Phase: Equatable {
        case idle
        case authenticating(String)
        case verificationRequired(String)
        case extracted(veid: String, apiKey: String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastDiagnostic: ConnectionDiagnosticRecord?
    private(set) var isTimeoutPaused = false

    let webView: WKWebView
    private let dataStore: WKWebsiteDataStore
    private let loginMirrors: [URL]

    private var mirrorIndex = 0
    private var prewarmed = false
    private var activeAttempt = false
    private var submittedCredentials = false
    private var visitedExportPage = false
    private var visitedManageServices = false
    private var visitedLegacyProducts = false
    private var visitedProductDetails = false
    private var clickedShowKey = false
    private var framesetRetryCount = 0
    private var servicesRenderRetries = 0
    private var lastObservedHTTPCode: Int?
    private var lastObservedRoute: String = "/clientarea.php"
    private var pendingCSVFallbackFailure: (stage: String, route: String, message: String)?
    private var pendingEmail: String?
    private var pendingPassword: String?
    private var timeoutTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    init(loginMirrors: [URL]? = nil) {
        let store = WKWebsiteDataStore.nonPersistent()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        self.dataStore = store
        self.loginMirrors = loginMirrors ?? [
            URL(string: "https://bwh81.net/clientarea.php")!,
            URL(string: "https://bwh89.net/clientarea.php")!,
            URL(string: "https://bandwagonhost.com/clientarea.php")!,
        ]
        self.webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 280), configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self
    }

    func prewarm() {
        guard !prewarmed, !loginMirrors.isEmpty else { return }
        prewarmed = true
        mirrorIndex = 0
        lastObservedRoute = ConnectionDiagnostics.sanitizeRoute(loginMirrors[0].absoluteString)
        webView.load(URLRequest(url: loginMirrors[0], timeoutInterval: 25))
    }

    func startLogin(email: String, password: inout String) {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = password
        password = ""

        guard !trimmedEmail.isEmpty, !secret.isEmpty else {
            recordFailure(
                stage: "登录参数校验",
                route: "/clientarea.php",
                httpCode: nil,
                error: nil,
                message: "请输入搬瓦工注册邮箱与密码。"
            )
            return
        }

        timeoutTask?.cancel()
        pollTask?.cancel()
        activeAttempt = true
        isTimeoutPaused = false
        submittedCredentials = false
        visitedExportPage = false
        visitedManageServices = false
        visitedLegacyProducts = false
        visitedProductDetails = false
        clickedShowKey = false
        framesetRetryCount = 0
        servicesRenderRetries = 0
        lastObservedHTTPCode = nil
        lastObservedRoute = "/clientarea.php"
        pendingCSVFallbackFailure = nil
        lastDiagnostic = nil
        pendingEmail = trimmedEmail
        pendingPassword = secret
        phase = .authenticating("正在连接搬瓦工安全登录页…")
        armTimeout(seconds: 50)

        let current = webView.url?.absoluteString ?? ""
        let onUsableLoginOrigin = !current.isEmpty && current != "about:blank" && current.contains("clientarea.php")
        if !onUsableLoginOrigin {
            prewarmed = true
            webView.load(URLRequest(url: loginMirrors[mirrorIndex], timeoutInterval: 25))
        } else if !webView.isLoading {
            Task { await advanceAutomation() }
        }
    }

    private func armTimeout(seconds: Double) {
        timeoutTask?.cancel()
        isTimeoutPaused = false
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.activeAttempt else { return }
            if case .verificationRequired = self.phase { return }
            self.wipeTransientSecrets()
            self.activeAttempt = false
            self.recordFailure(
                stage: self.submittedCredentials ? "登录后服务提取超时" : "官网登录页加载超时",
                route: self.lastObservedRoute,
                httpCode: self.lastObservedHTTPCode,
                error: URLError(.timedOut),
                message: "官网登录响应超时：网络较慢或当前代理链路不通，请检查代理后重试，或展开左下角「手动输入 API」。"
            )
        }
    }

    private func pauseTimeoutForVerification() {
        timeoutTask?.cancel()
        timeoutTask = nil
        isTimeoutPaused = true
    }

    private func enterVerificationRequired(_ hint: String) {
        pauseTimeoutForVerification()
        phase = .verificationRequired(hint)
    }

    private func resumeTimeoutIfPaused() {
        if isTimeoutPaused {
            armTimeout(seconds: 45)
        }
    }

    private func recordFailure(
        stage: String,
        route: String,
        httpCode: Int?,
        error: Error?,
        message: String
    ) {
        let diag = ConnectionDiagnostics.record(
            service: "Bandwagon",
            stage: stage,
            route: route,
            httpCode: httpCode,
            error: error
        )
        lastDiagnostic = diag
        phase = .failed(message)
    }

    func cancelVerification() {
        guard case .verificationRequired = phase else { return }
        destroySession()
        phase = .idle
    }

    func destroySession() {
        timeoutTask?.cancel()
        timeoutTask = nil
        pollTask?.cancel()
        pollTask = nil
        isTimeoutPaused = false
        wipeTransientSecrets()
        activeAttempt = false
        submittedCredentials = false
        visitedExportPage = false
        visitedManageServices = false
        visitedLegacyProducts = false
        visitedProductDetails = false
        clickedShowKey = false
        framesetRetryCount = 0
        servicesRenderRetries = 0
        pendingCSVFallbackFailure = nil
        prewarmed = false
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.removeData(ofTypes: types, modifiedSince: .distantPast) {}
    }

    private func wipeTransientSecrets() {
        if var secret = pendingPassword {
            secret.removeAll(keepingCapacity: false)
        }
        pendingPassword = nil
        pendingEmail = nil
    }

    private func finishExtraction(veid: String, apiKey: String) async {
        timeoutTask?.cancel()
        pollTask?.cancel()
        isTimeoutPaused = false
        activeAttempt = false
        pendingCSVFallbackFailure = nil
        ConnectionDiagnostics.clear(for: "Bandwagon")
        lastDiagnostic = nil
        wipeTransientSecrets()
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let store = dataStore
        Task { @MainActor in
            await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        }
        phase = .extracted(veid: veid, apiKey: apiKey)
    }

    // MARK: - WKUIDelegate & WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.targetFrame?.isMainFrame != false,
           let url = navigationAction.request.url,
           url.absoluteString != "about:blank" {
            lastObservedRoute = ConnectionDiagnostics.sanitizeRoute(url.absoluteString)
        }
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        if navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse {
            lastObservedHTTPCode = http.statusCode
            if let url = http.url {
                lastObservedRoute = ConnectionDiagnostics.sanitizeRoute(url.absoluteString)
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard activeAttempt else { return }
        Task { await advanceAutomation() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    private func handleNavigationFailure(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 {
            return
        }
        if mirrorIndex + 1 < loginMirrors.count, !submittedCredentials {
            mirrorIndex += 1
            lastObservedRoute = ConnectionDiagnostics.sanitizeRoute(loginMirrors[mirrorIndex].absoluteString)
            webView.load(URLRequest(url: loginMirrors[mirrorIndex], timeoutInterval: 25))
            return
        }
        guard activeAttempt else { return }
        wipeTransientSecrets()
        activeAttempt = false
        timeoutTask?.cancel()
        pollTask?.cancel()
        isTimeoutPaused = false
        recordFailure(
            stage: submittedCredentials ? "登录后跳转中断" : "官网登录页连接失败",
            route: lastObservedRoute,
            httpCode: lastObservedHTTPCode,
            error: error,
            message: "无法连接搬瓦工官网，请检查网络或本地代理设置，或展开左下角「手动输入 API」。"
        )
    }

    // MARK: - DOM State Machine

    private func advanceAutomation() async {
        guard activeAttempt else { return }
        let currentURL = webView.url?.absoluteString ?? ""
        if !currentURL.isEmpty, currentURL != "about:blank" {
            lastObservedRoute = ConnectionDiagnostics.sanitizeRoute(currentURL)
        }
        let host = webView.url?.host?.lowercased() ?? ""

        if host.contains("64clouds.com") || host.contains("itsyourip.com") || host.contains("kiwivm") {
            resumeTimeoutIfPaused()
            await extractFromKiwiVM(currentURL: currentURL)
            return
        }

        await advanceClientArea(currentURL: currentURL)
    }

    private func evaluateCSVPayload(_ text: String, sourceRoute: String) -> BandwagonCSVParseResult {
        let outcome = BandwagonCSVExportParser.parse(text)
        switch outcome {
        case .notCSV, .activeCredentials, .allServicesTerminated:
            break
        case .activeServiceMissingAPIKey:
            pendingCSVFallbackFailure = (
                stage: "服务列表 CSV 导出",
                route: sourceRoute,
                message: "已识别到在用主机，但官网导出列表中 API Key 为空；请展开左下角「手动输入 API」或先在 KiwiVM 生成密钥。"
            )
        case .unexpectedHeader:
            pendingCSVFallbackFailure = (
                stage: "服务列表 CSV 表头校验",
                route: sourceRoute,
                message: "官网批量导出表头字段变更，未能映射 VEID 或 API_KEY；请改用左下角「手动输入 API」。"
            )
        }
        return outcome
    }

    private func advanceClientArea(currentURL: String) async {
        // Real BandwagonHost VPS list routes are `/services` (Manage Services UI)
        // and legacy `/clientarea.php?action=products`. CSV parsing is performed in
        // Swift (`BandwagonCSVExportParser`) by header name, never hardcoded indices.
        let inspectScript = """
        function resolveHref(rawHref, baseHref) {
            if (!rawHref) return '';
            const trimmed = rawHref.trim();
            if (!trimmed || trimmed.startsWith('#') || trimmed.toLowerCase().startsWith('javascript:')) {
                return '';
            }
            try {
                return new URL(trimmed, baseHref).href;
            } catch (e) {
                return '';
            }
        }

        function isVisibleInput(el) {
            if (!el) return false;
            const t = (el.getAttribute('type') || '').toLowerCase();
            if (t === 'hidden') return false;
            const style = window.getComputedStyle(el);
            return style.display !== 'none' && style.visibility !== 'hidden';
        }

        function scanDocForEntryPoints(doc, baseHref) {
            let jsExportUrl = '';
            let jsKiwiUrl = '';
            let jsDetailsUrl = '';
            const anchors = Array.from(doc.querySelectorAll('a[href]'));
            for (const a of anchors) {
                const rawHref = a.getAttribute('href') || '';
                const fullHref = resolveHref(rawHref, baseHref);
                if (!fullHref) continue;
                const label = (a.innerText || a.textContent || a.title || '').trim();
                if (!jsExportUrl && (/Export\\s+all\\s+services/i.test(label) || /private\\s+API\\s+keys/i.test(label) || /api.*export|export.*api/i.test(fullHref))) {
                    jsExportUrl = fullHref;
                }
                const matchesKiwiURL = /kiwivm|64clouds\\.com|itsyourip\\.com|modop=custom/i.test(fullHref);
                const matchesKiwiLabel = /KiwiVM\\s*Control\\s*Panel|Open\\s*KiwiVM|\\bKiwiVM\\b/i.test(label);
                if (!jsKiwiUrl && (matchesKiwiURL || matchesKiwiLabel)) {
                    jsKiwiUrl = fullHref;
                }
                if (!jsDetailsUrl && /clientarea\\.php\\?action=productdetails&id=[0-9]+/i.test(fullHref)) {
                    jsDetailsUrl = fullHref;
                }
            }
            return { exportUrl: jsExportUrl, kiwiUrl: jsKiwiUrl, detailsUrl: jsDetailsUrl };
        }

        const titleText = document.title || '';
        const bodyText = (document.body ? document.body.innerText : '') || '';
        const htmlText = (document.documentElement ? document.documentElement.innerHTML : '') || '';
        const pathName = window.location.pathname || '';
        const originHref = window.location.href;

        const jsCloudflare = /Just a moment|Attention Required|Checking your browser/i.test(titleText)
            || !!document.querySelector('#challenge-running, #challenge-stage, #cf-please-wait');
        const jsTurnstile = !!document.querySelector('.cf-turnstile, iframe[src*="challenges.cloudflare.com"]');
        const jsRecaptcha = !!document.querySelector('.g-recaptcha, iframe[src*="recaptcha"], iframe[src*="hcaptcha"]');
        const jsImageCaptcha = !!document.querySelector('img[src*="verifyimage"]');

        // Must check visible inputs only so hidden username/password fields on WHMCS 2FA pages never mask 2FA.
        const userCandidates = Array.from(document.querySelectorAll('input[name="username"], input[type="email"]'));
        const passCandidates = Array.from(document.querySelectorAll('input[name="password"], input[type="password"]'));
        const hasVisibleUser = userCandidates.some(isVisibleInput);
        const hasVisiblePass = passCandidates.some(isVisibleInput);
        const jsHasLoginForm = hasVisibleUser && hasVisiblePass;

        const hasLogoutLink = !!document.querySelector('a[href*="logout.php"], a[href*="logout"]');
        const onStandaloneServices = pathName.indexOf('/services') === 0
            && (/Back to Client Area|Export all services|Old version of this page|KiwiVM/i.test(bodyText)
                || !!document.querySelector('a[href*="clientarea.php"]'));
        const looksLikeCsvDocument = /\\bVEID\\s*,/i.test(bodyText) || /\\bAPI_KEY\\b.*\\bIS_TERMINATED\\b|\\bIS_TERMINATED\\b.*\\bAPI_KEY\\b/i.test(bodyText);
        const jsIsLoggedIn = !jsHasLoginForm && (hasLogoutLink || onStandaloneServices || looksLikeCsvDocument);

        // Detect both Email 2FA ("Verification Code" / sent code to email) and TOTP 2FA.
        const twoFactorSelector = 'input[name="key"], input[name="twofa"], input[name="totp"], input[name*="twofa" i], input[name*="otp" i], input[name*="verify" i], input[name="code"], input[name="emailcode"], input[name="securitycode"]';
        const visibleTwoFactorInputs = Array.from(document.querySelectorAll(twoFactorSelector)).filter(isVisibleInput);
        const visibleGenericCodeInputs = Array.from(document.querySelectorAll('form input[type="text"], form input[type="tel"], form input[type="number"]')).filter(isVisibleInput);
        const mentionsTwoFactorOrEmailCode = /Two-Factor|Second Factor|Two Factor|Verification Code|Email Verification|Security Verification|Login Verification|verification code.*email|sent.*code.*email|两步验证|邮箱验证|安全验证/i.test(bodyText);
        const jsHasTwoFactor = !jsHasLoginForm && !jsIsLoggedIn && !jsImageCaptcha && (
            visibleTwoFactorInputs.length > 0
            || (mentionsTwoFactorOrEmailCode && visibleGenericCodeInputs.length > 0)
        );
        const jsIsEmailTwoFactor = jsHasTwoFactor && /email|sent.*code|Verification Code|邮箱/i.test(bodyText);

        const alertEl = document.querySelector('.alert-danger, .errorbox, .alert-error, .logincontainer .alert');
        const alertText = alertEl ? (alertEl.innerText || '').trim() : '';
        const jsHasLoginError = alertText.length > 0
            || (jsHasLoginForm && /Login Details Incorrect|incorrect|invalid|failed/i.test(alertText));
        const jsErrorCaptcha = /captcha|security image|human|图形验证码/i.test(alertText);

        let jsKiwiAction = '';
        let jsKiwiHref = '';
        let jsExportHref = '';
        let jsDetailsHref = '';
        let jsFetchedCsvPayload = looksLikeCsvDocument ? (bodyText + '\\n' + htmlText) : '';
        let jsFetchedCsvRoute = looksLikeCsvDocument ? originHref : '';
        let jsExportHttpStatus = 0;

        if (jsIsLoggedIn && !jsFetchedCsvPayload) {
            const localScan = scanDocForEntryPoints(document, originHref);
            jsExportHref = localScan.exportUrl;
            jsKiwiHref = localScan.kiwiUrl;
            jsDetailsHref = localScan.detailsUrl;

            const probePaths = [];
            if (!jsExportHref) {
                probePaths.push('/services', '/clientarea.php?action=products');
            }
            for (const p of probePaths) {
                try {
                    const resp = await fetch(p, { credentials: 'same-origin' });
                    if (!resp.ok) continue;
                    const txt = await resp.text();
                    if (/\\bVEID\\s*,/i.test(txt)) {
                        jsFetchedCsvPayload = txt;
                        jsFetchedCsvRoute = p;
                        jsExportHttpStatus = resp.status;
                        break;
                    }
                    const parsed = new DOMParser().parseFromString(txt, 'text/html');
                    const baseHref = resp.url || (window.location.origin + p);
                    const remoteScan = scanDocForEntryPoints(parsed, baseHref);
                    if (!jsExportHref && remoteScan.exportUrl) jsExportHref = remoteScan.exportUrl;
                    if (!jsKiwiHref && remoteScan.kiwiUrl) jsKiwiHref = remoteScan.kiwiUrl;
                    if (!jsDetailsHref && remoteScan.detailsUrl) jsDetailsHref = remoteScan.detailsUrl;
                    if (jsExportHref) break;
                } catch (e) {}
            }

            if (!jsFetchedCsvPayload && jsExportHref) {
                try {
                    const csvResp = await fetch(jsExportHref, { credentials: 'same-origin' });
                    jsExportHttpStatus = csvResp.status;
                    if (csvResp.ok) {
                        jsFetchedCsvPayload = await csvResp.text();
                        jsFetchedCsvRoute = jsExportHref;
                    }
                } catch (e) {}
            }
        }

        return {
            isCloudflareInterstitial: jsCloudflare,
            hasTurnstile: jsTurnstile,
            hasRecaptcha: jsRecaptcha,
            hasImageCaptcha: jsImageCaptcha,
            hasTwoFactor: jsHasTwoFactor,
            isEmailTwoFactor: jsIsEmailTwoFactor,
            hasLoginForm: jsHasLoginForm,
            hasLoginError: jsHasLoginError,
            alertMessage: alertText,
            errorMentionsCaptcha: jsErrorCaptcha,
            isLoggedIn: jsIsLoggedIn,
            onStandaloneServices,
            exportHref: jsExportHref,
            exportHttpStatus: jsExportHttpStatus,
            fetchedCsvPayload: jsFetchedCsvPayload,
            fetchedCsvRoute: jsFetchedCsvRoute,
            kiwiAction: jsKiwiAction,
            kiwiHref: jsKiwiHref,
            detailsHref: jsDetailsHref
        };
        """

        guard let raw = try? await webView.callAsyncJavaScript(
            inspectScript,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? [String: Any] else {
            return
        }

        await handleClientAreaSnapshot(raw, currentURL: currentURL)
    }

    func handleClientAreaSnapshot(_ raw: [String: Any], currentURL: String) async {
        guard activeAttempt else { return }
        let exportStatus = (raw["exportHttpStatus"] as? Int) ?? 0
        if exportStatus > 0 {
            lastObservedHTTPCode = exportStatus
        }

        // 1. Authoritative Swift CSV header-mapped parsing whenever CSV export text is present.
        if let csvPayload = raw["fetchedCsvPayload"] as? String, !csvPayload.isEmpty {
            let csvRoute = (raw["fetchedCsvRoute"] as? String) ?? lastObservedRoute
            let csvOutcome = evaluateCSVPayload(csvPayload, sourceRoute: csvRoute)
            switch csvOutcome {
            case .activeCredentials(let veid, let apiKey):
                await finishExtraction(veid: veid, apiKey: apiKey)
                return
            case .allServicesTerminated:
                activeAttempt = false
                timeoutTask?.cancel()
                pollTask?.cancel()
                isTimeoutPaused = false
                recordFailure(
                    stage: "服务列表筛选 (IS_TERMINATED)",
                    route: csvRoute,
                    httpCode: lastObservedHTTPCode ?? 200,
                    error: nil,
                    message: "已登录搬瓦工账号，但未找到处于有效期内的在用主机（已取消或到期终止的主机已自动忽略）。"
                )
                return
            case .activeServiceMissingAPIKey, .unexpectedHeader, .notCSV:
                // Fall through to KiwiVM `main-exec.php?mode=api` SSO fallback below!
                break
            }
        }

        let isCloudflare = (raw["isCloudflareInterstitial"] as? Bool) == true
        let isLoggedIn = (raw["isLoggedIn"] as? Bool) == true
        let onStandaloneServices = (raw["onStandaloneServices"] as? Bool) == true
        let hasLoginForm = (raw["hasLoginForm"] as? Bool) == true
        let hasLoginError = (raw["hasLoginError"] as? Bool) == true
        let errorMentionsCaptcha = (raw["errorMentionsCaptcha"] as? Bool) == true
        let hasTwoFactor = (raw["hasTwoFactor"] as? Bool) == true
        let isEmailTwoFactor = (raw["isEmailTwoFactor"] as? Bool) == true
        let hasCaptcha = (raw["hasTurnstile"] as? Bool) == true
            || (raw["hasRecaptcha"] as? Bool) == true
            || (raw["hasImageCaptcha"] as? Bool) == true

        if isCloudflare && !hasLoginForm && !isLoggedIn {
            enterVerificationRequired("检测到 Cloudflare 安全验证，请在下方验证区完成验证后继续（倒计时已暂停）。")
            return
        }

        if isLoggedIn {
            resumeTimeoutIfPaused()
            wipeTransientSecrets()
            phase = .authenticating("已登录搬瓦工，正在自动提取 VEID 与 API Key…")

            let exportHref = (raw["exportHref"] as? String) ?? ""
            if !exportHref.isEmpty, !visitedExportPage, pendingCSVFallbackFailure == nil, let url = URL(string: exportHref) {
                visitedExportPage = true
                webView.load(URLRequest(url: url))
                return
            }
            let kiwiHref = (raw["kiwiHref"] as? String) ?? ""
            if !kiwiHref.isEmpty, let url = URL(string: kiwiHref) {
                webView.load(URLRequest(url: url))
                return
            }
            // Attempt DOM form / button KiwiVM click on the currently rendered page
            if await triggerKiwiVMButtonIfPresent() {
                return
            }
            let detailsHref = (raw["detailsHref"] as? String) ?? ""
            if !detailsHref.isEmpty, !visitedProductDetails, let url = URL(string: detailsHref) {
                visitedProductDetails = true
                webView.load(URLRequest(url: url))
                return
            }
            if !visitedManageServices,
               let origin = webView.url.flatMap({ URL(string: "/", relativeTo: $0)?.absoluteURL }),
               let manageURL = URL(string: "services", relativeTo: origin)?.absoluteURL {
                visitedManageServices = true
                webView.load(URLRequest(url: manageURL))
                return
            }
            if onStandaloneServices && servicesRenderRetries < 2 {
                servicesRenderRetries += 1
                try? await Task.sleep(for: .milliseconds(500))
                guard activeAttempt else { return }
                await advanceClientArea(currentURL: webView.url?.absoluteString ?? currentURL)
                return
            }
            if !visitedLegacyProducts,
               let origin = webView.url.flatMap({ URL(string: "/", relativeTo: $0)?.absoluteURL }),
               let productsURL = URL(string: "clientarea.php?action=products", relativeTo: origin)?.absoluteURL {
                visitedLegacyProducts = true
                webView.load(URLRequest(url: productsURL))
                return
            }

            activeAttempt = false
            timeoutTask?.cancel()
            pollTask?.cancel()
            isTimeoutPaused = false
            if let fallbackIssue = pendingCSVFallbackFailure {
                recordFailure(
                    stage: fallbackIssue.stage,
                    route: fallbackIssue.route,
                    httpCode: lastObservedHTTPCode ?? 200,
                    error: nil,
                    message: fallbackIssue.message
                )
            } else {
                recordFailure(
                    stage: "服务列表主机检索",
                    route: lastObservedRoute,
                    httpCode: lastObservedHTTPCode ?? 200,
                    error: nil,
                    message: "该账号下未找到处于有效期的 KiwiVM 主机服务，可展开左下角「手动输入 API」。"
                )
            }
            return
        }

        if hasTwoFactor {
            wipeTransientSecrets()
            let hint = isEmailTwoFactor
                ? "检测到搬瓦工邮箱安全验证码，请在下方验证区填入邮件验证码并提交（超时计时已暂停，提交后自动续跑提取）。"
                : "检测到账号开启了两步验证，请在下方验证区输入验证码完成登录（超时计时已暂停）。"
            enterVerificationRequired(hint)
            return
        }

        if hasLoginForm {
            if submittedCredentials {
                wipeTransientSecrets()
                if hasCaptcha || errorMentionsCaptcha {
                    enterVerificationRequired("官网要求完成验证码校验，请在下方验证区内完成验证并点击登录。")
                    return
                }
                if hasLoginError {
                    activeAttempt = false
                    timeoutTask?.cancel()
                    isTimeoutPaused = false
                    recordFailure(
                        stage: "官网账号密码校验",
                        route: "/dologin.php",
                        httpCode: lastObservedHTTPCode ?? 200,
                        error: nil,
                        message: "搬瓦工账号邮箱或密码不正确，请核对后重试（请勿连续多次提交以免触发限流）。"
                    )
                    return
                }
            }

            if let email = pendingEmail, let password = pendingPassword {
                let fillScript = """
                const isVis = (el) => {
                    if (!el) return false;
                    const t = (el.getAttribute('type') || '').toLowerCase();
                    return t !== 'hidden';
                };
                const userField = Array.from(document.querySelectorAll('input[name="username"], input[type="email"]')).find(isVis);
                const passField = Array.from(document.querySelectorAll('input[name="password"], input[type="password"]')).find(isVis);
                if (!userField || !passField) return false;
                userField.focus();
                userField.value = email;
                userField.dispatchEvent(new Event('input', { bubbles: true }));
                userField.dispatchEvent(new Event('change', { bubbles: true }));
                passField.focus();
                passField.value = pwd;
                passField.dispatchEvent(new Event('input', { bubbles: true }));
                passField.dispatchEvent(new Event('change', { bubbles: true }));
                if (!holdSubmit) {
                    const form = passField.closest('form') || document.querySelector('form[action*="dologin"]');
                    if (form) {
                        const btn = form.querySelector('input[type="submit"], button[type="submit"], #login');
                        if (btn) {
                            btn.click();
                        } else if (typeof form.requestSubmit === 'function') {
                            form.requestSubmit();
                        } else {
                            form.submit();
                        }
                        return true;
                    }
                }
                return true;
                """
                if !webView.isLoading, let loadedURL = webView.url, loadedURL.absoluteString != "about:blank" {
                    _ = try? await webView.callAsyncJavaScript(
                        fillScript,
                        arguments: [
                            "email": email,
                            "pwd": password,
                            "holdSubmit": hasCaptcha,
                        ],
                        in: nil,
                        contentWorld: .page
                    )
                }
                wipeTransientSecrets()
                submittedCredentials = true

                if hasCaptcha {
                    enterVerificationRequired("需要完成人机验证，完成后点击验证区内的 Login 即可自动提取密钥。")
                } else {
                    phase = .authenticating("正在校验搬瓦工账号凭证…")
                }
                return
            }
        }

        if hasCaptcha {
            enterVerificationRequired("检测到安全人机验证，请在下方验证区内点击通过。")
        }
    }

    private func triggerKiwiVMButtonIfPresent() async -> Bool {
        guard !webView.isLoading, let loadedURL = webView.url, loadedURL.absoluteString != "about:blank" else {
            return false
        }
        let clickScript = """
        const forms = Array.from(document.querySelectorAll('form'));
        for (const f of forms) {
            const fAction = f.getAttribute('action') || '';
            const fText = (f.innerText || '') + ' ' + Array.from(f.querySelectorAll('input')).map(i => i.value || '').join(' ');
            if (/kiwivm|64clouds\\.com|itsyourip\\.com/i.test(fAction) || /KiwiVM\\s*Control\\s*Panel|Open\\s*KiwiVM/i.test(fText)) {
                f.removeAttribute('target');
                const submitter = f.querySelector('input[type="submit"], button[type="submit"], button, input[type="button"]');
                if (submitter) {
                    submitter.removeAttribute('formtarget');
                    submitter.click();
                } else {
                    f.submit();
                }
                return true;
            }
        }
        const buttons = Array.from(document.querySelectorAll('input[type="button"], input[type="submit"], button'));
        for (const b of buttons) {
            const bLabel = (b.value || b.innerText || b.textContent || '').trim();
            const bOnclick = b.getAttribute('onclick') || '';
            if (/KiwiVM/i.test(bLabel) || /kiwivm|64clouds|itsyourip/i.test(bOnclick)) {
                b.click();
                return true;
            }
        }
        return false;
        """
        return (try? await webView.callAsyncJavaScript(
            clickScript,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? Bool) == true
    }

    // MARK: - KiwiVM (`<frameset>` + `main-exec.php?mode=api`) Fallback Extraction

    private func extractFromKiwiVM(currentURL: String) async {
        wipeTransientSecrets()
        phase = .authenticating("正在读取 KiwiVM VEID 与 API Key…")

        let kiwiScript = """
        const docs = [document];
        try {
            for (let jsIdx = 0; jsIdx < window.frames.length; jsIdx++) {
                try {
                    if (window.frames[jsIdx].document) {
                        docs.push(window.frames[jsIdx].document);
                    }
                } catch (e) {}
            }
        } catch (e) {}

        const jsIsFrameset = document.getElementsByTagName('frameset').length > 0;
        let jsCombinedText = '';
        let jsCombinedHTML = '';
        let jsApiMenuHref = '';
        let jsContentFrameSrc = '';

        const frameEls = Array.from(document.querySelectorAll('frame[src], iframe[src]'));
        for (const fe of frameEls) {
            if (fe.src && /main-exec\\.php/i.test(fe.src)) {
                jsContentFrameSrc = fe.src;
            }
        }

        for (const d of docs) {
            const dText = (d.body ? d.body.innerText : '') || '';
            const dHTML = (d.documentElement ? d.documentElement.innerHTML : '') || '';
            jsCombinedText += '\\n' + dText;
            jsCombinedHTML += '\\n' + dHTML;

            if (!jsApiMenuHref) {
                const links = Array.from(d.querySelectorAll('a[href]'));
                for (const a of links) {
                    const h = a.href || '';
                    const label = (a.innerText || a.textContent || '').trim();
                    if (/mode=api/i.test(h) || /^API$|^REST\\s*API$|^API\\s*管理$/i.test(label)) {
                        if (h && !h.toLowerCase().startsWith('javascript:')) {
                            jsApiMenuHref = h;
                            break;
                        }
                    }
                }
            }
        }

        const keyMatch = jsCombinedHTML.match(/private_[A-Za-z0-9_-]{16,64}/)
            || jsCombinedText.match(/private_[A-Za-z0-9_-]{16,64}/);

        let jsFoundVeid = '';
        const veidPatterns = [
            /Your\\s+VEID\\s*[:：]?\\s*([0-9]{4,12})/i,
            /\\bVEID\\s*[:：=]\\s*["']?([0-9]{4,12})/i,
            /\\$veid\\s*=\\s*["']?([0-9]{4,12})/i,
            /veid=([0-9]{4,12})/i,
            /VPS\\s+ID\\s*[:：]?\\s*([0-9]{4,12})/i
        ];
        for (const re of veidPatterns) {
            const m = jsCombinedText.match(re) || jsCombinedHTML.match(re);
            if (m && m[1]) {
                jsFoundVeid = m[1];
                break;
            }
        }

        let jsTriggeredShow = false;
        if (!keyMatch) {
            for (const d of docs) {
                const controls = Array.from(d.querySelectorAll('input[type="submit"], input[type="button"], button, a'));
                for (const el of controls) {
                    const label = (el.value || el.innerText || el.textContent || '').trim();
                    if (/^Show\\s*API\\s*Key$/i.test(label) || /显示\\s*API\\s*密钥/i.test(label)) {
                        el.click();
                        jsTriggeredShow = true;
                        break;
                    }
                }
                if (jsTriggeredShow) break;
            }
        }

        const jsOnApiPage = /mode=api/i.test(window.location.href)
            || /REST\\s*API|Your\\s+API\\s+KEY|Show\\s+API\\s+Key/i.test(jsCombinedText);

        return {
            isFrameset: jsIsFrameset,
            onApiPage: jsOnApiPage,
            apiMenuHref: jsApiMenuHref,
            contentFrameSrc: jsContentFrameSrc,
            veid: jsFoundVeid,
            apiKey: keyMatch ? keyMatch[0] : '',
            triggeredShow: jsTriggeredShow
        };
        """

        guard let result = try? await webView.callAsyncJavaScript(
            kiwiScript,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? [String: Any] else {
            return
        }

        let veid = (result["veid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let apiKey = (result["apiKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let triggeredShow = (result["triggeredShow"] as? Bool) == true
        let onApiPage = (result["onApiPage"] as? Bool) == true
        let isFrameset = (result["isFrameset"] as? Bool) == true
        let apiMenuHref = (result["apiMenuHref"] as? String) ?? ""
        let contentFrameSrc = (result["contentFrameSrc"] as? String) ?? ""

        if !veid.isEmpty, !apiKey.isEmpty {
            await finishExtraction(veid: veid, apiKey: apiKey)
            return
        }

        if triggeredShow && !clickedShowKey {
            clickedShowKey = true
            pollTask?.cancel()
            pollTask = Task { [weak self] in
                for delayMs in [700, 1600] {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled, let self, self.activeAttempt else { return }
                    await self.extractFromKiwiVM(currentURL: self.webView.url?.absoluteString ?? currentURL)
                }
            }
            return
        }

        if !onApiPage {
            if !apiMenuHref.isEmpty, let apiURL = URL(string: apiMenuHref) {
                webView.load(URLRequest(url: apiURL))
                return
            }
            if isFrameset && framesetRetryCount < 2 {
                framesetRetryCount += 1
                try? await Task.sleep(for: .milliseconds(400))
                guard activeAttempt else { return }
                await extractFromKiwiVM(currentURL: webView.url?.absoluteString ?? currentURL)
                return
            }
            let baseForAPI = (!contentFrameSrc.isEmpty ? URL(string: contentFrameSrc) : nil) ?? webView.url
            if let base = baseForAPI,
               let execAPI = URL(string: "main-exec.php?mode=api", relativeTo: base)?.absoluteURL {
                webView.load(URLRequest(url: execAPI))
                return
            }
        }

        if clickedShowKey && webView.isLoading {
            return
        }

        timeoutTask?.cancel()
        pollTask?.cancel()
        isTimeoutPaused = false
        activeAttempt = false
        recordFailure(
            stage: "KiwiVM API 页面提取",
            route: "/main-exec.php?mode=api",
            httpCode: lastObservedHTTPCode ?? 200,
            error: nil,
            message: pendingCSVFallbackFailure?.message
                ?? "未能从 KiwiVM 面板读取到有效的 API Key，请展开左下角「手动输入 API」绑定。"
        )
    }
}

/// Hosts the pre-warmed `WKWebView` inline ONLY when 2FA or CAPTCHA verification is needed.
struct BandwagonInlineVerificationWebView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        webView.translatesAutoresizingMaskIntoConstraints = false
        if webView.superview !== container {
            webView.removeFromSuperview()
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
