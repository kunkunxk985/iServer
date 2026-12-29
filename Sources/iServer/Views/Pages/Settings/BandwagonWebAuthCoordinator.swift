import Combine
import Foundation
import WebKit

/// One ephemeral WebKit instance per login. Only this coordinator can advance
/// from a confirmed account page to its services, then to a selected host.
@MainActor
final class BandwagonWebAuthCoordinator: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case authenticating(String)
        case verificationRequired(BandwagonVerification)
        case choosingHost([BandwagonHost])
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var codeStatus: BandwagonCodeStatus = .waiting
    @Published private(set) var verificationSite = ""
    private(set) var lastDiagnostic: ConnectionDiagnosticRecord?
    private(set) var webView: WKWebView?
    var isTimeoutPaused: Bool {
        if case .verificationRequired = phase { return true }
        return false
    }

    // The origin disclosed by the login form stays fixed throughout an attempt.
    static let defaultLoginURL = URL(string: "https://bwh81.net/clientarea.php")!
    let loginURL: URL
    private var credentials: (email: String, password: String)?
    private var services: [BandwagonService] = []
    private var submitted = false
    private var requestedList = false
    private var requestedLegacyList = false
    private var reviewingExport = false
    private var lastHTTPCode: Int?
    private var route = "/clientarea.php"
    private var timeoutTask: Task<Void, Never>?
    private var pageTask: Task<Void, Never>?
    private var navigation: WKNavigation?
    private var codeTask: Task<Void, Never>?
    private var codeSubmittedAt: ContinuousClock.Instant?
    private var codeNavigation: WKNavigation?

    init(loginURL: URL = BandwagonWebAuthCoordinator.defaultLoginURL) {
        self.loginURL = loginURL
        super.init()
    }

    // MARK: - Lifetime

    func startLogin(email: String, password: inout String) {
        let name = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = password
        password = ""
        destroySession()
        guard !name.isEmpty, !secret.isEmpty else {
            fail("登录参数校验", "请输入 Bandwagon 账号的邮箱和密码。")
            return
        }
        guard allows(loginURL) else {
            fail("登录地址校验", "无法识别 Bandwagon 登录地址。")
            return
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 680, height: 400), configuration: config)
        view.navigationDelegate = self
        webView = view
        credentials = (name, secret)
        phase = .authenticating("正在连接 Bandwagon…")
        armTimeout()
        load(loginURL)
    }

    /// The only native code submission path. Submit once, on an explicit user
    /// action, to the original provider form in this exact document.
    func submitCode(_ input: inout String) {
        let value = input.filter { !$0.isWhitespace }
        input = ""
        guard case .verificationRequired(let challenge) = phase, challenge.usesCode,
              codeStatus.acceptsInput, !value.isEmpty, let view = webView, !view.isLoading,
              let url = view.url, allows(url) else { return }
        codeStatus = .checking
        codeNavigation = navigation
        codeSubmittedAt = .now
        codeTask?.cancel()
        codeTask = Task { [weak self, weak view] in
            guard let view, !Task.isCancelled, view === self?.webView,
                  self?.navigation === self?.codeNavigation else { return }
            let result = try? await view.callAsyncJavaScript(
                BandwagonLoginDocument.submitCode,
                arguments: ["expectedOrigin": Self.origin(url), "expectedEmail": challenge == .email, "enteredCode": value],
                in: nil, contentWorld: .defaultClient
            ) as? String
            guard !Task.isCancelled, let self, view === self.webView, !view.isLoading,
                  self.phase == .verificationRequired(challenge), self.codeStatus == .checking else { return }
            switch result {
            case "submitted": break
            case "invalid": self.codeStatus = .invalid
            default: self.codeStatus = .webpage
            }
        }
    }

    private func updateCodeStatus(_ flags: [String: Any], observations: Int) {
        guard case .verificationRequired(let challenge) = phase, challenge.usesCode else { return }
        if codeStatus == .checking, navigation === codeNavigation {
            // A stale error from the previous try can still be present during
            // an asynchronous submission. Don't re-enable the button on it.
            guard flags["expiredCode"] as? Bool == true || flags["invalidCode"] as? Bool == true,
                  let codeSubmittedAt, ContinuousClock.now - codeSubmittedAt >= .seconds(2) else { return }
        }
        let next: BandwagonCodeStatus
        if flags["expiredCode"] as? Bool == true {
            next = .expired
        } else if flags["accepts"] as? Bool != true {
            next = observations > 3 ? .webpage : .waiting
        } else if flags["invalidCode"] as? Bool == true || codeStatus == .invalid {
            next = .invalid
        } else if codeStatus == .webpage {
            return
        } else {
            next = .available
        }
        if next != codeStatus { codeStatus = next }
    }

    func cancelVerification() {
        guard isTimeoutPaused else { return }
        destroySession()
    }

    func destroySession() {
        endBrowsing()
        services.removeAll()
        lastDiagnostic = nil
        submitted = false
        requestedList = false
        requestedLegacyList = false
        reviewingExport = false
        lastHTTPCode = nil
        route = "/clientarea.php"
        phase = .idle
    }

    private func endBrowsing() {
        timeoutTask?.cancel()
        timeoutTask = nil
        pageTask?.cancel()
        pageTask = nil
        navigation = nil
        codeTask?.cancel()
        codeTask = nil
        codeSubmittedAt = nil
        codeNavigation = nil
        codeStatus = .waiting
        credentials = nil
        verificationSite = ""
        guard let view = webView else { return }
        webView = nil
        view.navigationDelegate = nil
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
        view.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
        ) {}
    }

    private func armTimeout() {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard let self, !Task.isCancelled, self.webView != nil, !self.isTimeoutPaused else { return }
            self.fail("等待官网响应", "Bandwagon 响应超时。请检查网络后重试，或切换到「API 密钥」。", URLError(.timedOut))
        }
    }

    private func verify(_ challenge: BandwagonVerification) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if challenge != .security { credentials = nil }
        if phase != .verificationRequired(challenge) {
            codeStatus = .waiting
            phase = .verificationRequired(challenge)
        }
    }

    private func progress(_ message: String) {
        if isTimeoutPaused { armTimeout() }
        phase = .authenticating(message)
    }

    private func fail(_ stage: String, _ message: String, _ error: Error? = nil) {
        lastDiagnostic = ConnectionDiagnostics.record(
            service: "Bandwagon", stage: stage, route: route, httpCode: lastHTTPCode, error: error
        )
        endBrowsing()
        services.removeAll()
        phase = .failed(message)
    }

}

// MARK: - Navigation boundary

extension BandwagonWebAuthCoordinator: WKNavigationDelegate {
    func allows(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.user == nil, url.password == nil else { return false }
        if host == "127.0.0.1", url.scheme == "http" {
            // Only an explicitly injected loopback fixture can enable HTTP.
            return loginURL.host == host && loginURL.scheme == "http" && loginURL.port == url.port
        }
        return url.scheme == "https" && (url.port == nil || url.port == 443)
            && loginURL == Self.defaultLoginURL && host == Self.defaultLoginURL.host
    }

    private func load(_ url: URL) {
        guard allows(url) else {
            fail("官网跳转校验", "登录页尝试前往不受支持的地址，已停止登录。")
            return
        }
        pageTask?.cancel()
        lastHTTPCode = nil
        navigation = webView?.load(URLRequest(url: url, timeoutInterval: 25))
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard view === webView else { return decisionHandler(.cancel) }
        guard let frame = action.targetFrame else { return decisionHandler(.cancel) }
        guard frame.isMainFrame else { return decisionHandler(.allow) }
        guard let url = action.request.url, allows(url) else {
            decisionHandler(.cancel)
            fail("官网跳转校验", "登录页尝试前往不受支持的地址，已停止登录。")
            return
        }
        // Never include form parameters or dynamic URL segments in diagnostics.
        route = Self.diagnosticRoute(url)
        decisionHandler(.allow)
    }

    private static func diagnosticRoute(_ url: URL) -> String {
        switch url.path {
        case "/clientarea.php", "/dologin.php", "/services", "/login": return ConnectionDiagnostics.sanitizeRoute(url.absoluteString)
        default: return "/account"
        }
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        guard view === webView else { return decisionHandler(.cancel) }
        if response.isForMainFrame {
            guard let url = response.response.url, allows(url) else {
                decisionHandler(.cancel)
                fail("官网响应校验", "无法确认官网页面地址，已停止登录。")
                return
            }
            route = Self.diagnosticRoute(url)
            lastHTTPCode = (response.response as? HTTPURLResponse)?.statusCode
        }
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard view === webView else { return }
        self.navigation = navigation
        codeTask?.cancel()
        pageTask?.cancel()
        lastHTTPCode = nil
    }

    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
        guard view === webView, navigation === self.navigation else { return }
        verificationSite = view.url?.host ?? ""
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        guard view === webView, navigation === self.navigation else { return }
        pageTask?.cancel()
        pageTask = Task { [weak self, weak view] in
            guard let view else { return }
            var previous: BandwagonLoginPage?
            var obscuredAccount = false
            var obscuredServices = false
            var observations = 0
            while !Task.isCancelled, self?.webView === view, !view.isLoading {
                guard let flags = try? await view.callAsyncJavaScript(
                    BandwagonLoginDocument.inspect, arguments: [:], in: nil, contentWorld: .defaultClient
                ) as? [String: Any] else {
                    if !Task.isCancelled, !view.isLoading, self?.webView === view {
                        self?.fail("识别登录页面", "无法读取官网页面，请重试或切换到「API 密钥」。")
                    }
                    return
                }
                guard !Task.isCancelled, self?.webView === view, !view.isLoading else { return }
                let returnedFromCode = self?.codeSubmittedAt != nil && self?.codeNavigation !== navigation
                    && (200..<300).contains(self?.lastHTTPCode ?? 0)
                var page = BandwagonLoginPage(flags, returnedFromCode: returnedFromCode)
                // Hiding a verification overlay can expose the same UI that
                // was underneath it. That alone never proves authentication.
                switch page {
                case .verification:
                    obscuredAccount = flags["account"] as? Bool == true
                        || (returnedFromCode && flags["clientHome"] as? Bool == true)
                    obscuredServices = flags["services"] as? Bool == true
                case .account where obscuredAccount, .services where obscuredServices:
                    page = .unknown
                default:
                    break
                }
                observations = previous == page ? observations + 1 : 1
                previous = page
                guard await self?.advance(page, in: view, observations: observations) == true else { return }
                if case .verification = page {
                    self?.updateCodeStatus(flags, observations: observations)
                } else if page == .unknown {
                    if self?.codeStatus == .checking, returnedFromCode, observations >= 6 {
                        self?.codeStatus = .review
                    } else if self?.codeStatus == .available {
                        self?.codeStatus = .webpage
                    }
                }
                if self?.codeStatus == .checking, let started = self?.codeSubmittedAt,
                   ContinuousClock.now - started > .seconds(18) {
                    self?.codeStatus = page == .unknown ? .review : .webpage
                }
                // Same-document form submissions and asynchronously inserted challenges
                // don't produce a navigation callback. Reinspect the DOM without network I/O.
                let interval = self?.isTimeoutPaused == true ? 550 : 260
                do { try await Task.sleep(for: .milliseconds(interval)) } catch { return }
            }
        }
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(view, navigation, error)
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(view, navigation, error)
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        guard view === webView else { return }
        fail("加载官网", "登录页面意外关闭，请重新登录。")
    }

    private func handleFailure(_ view: WKWebView, _ navigation: WKNavigation?, _ error: Error) {
        guard view === webView, navigation === self.navigation else { return }
        if (error as? URLError)?.code == .cancelled { return }
        fail("连接官网", "无法连接 Bandwagon，请检查网络后重试。", error)
    }

}

// MARK: - Login and verification

extension BandwagonWebAuthCoordinator {
    /// Return true only when the current document still needs observation.
    private func advance(_ page: BandwagonLoginPage, in view: WKWebView, observations: Int) async -> Bool {
        guard let url = view.url, allows(url) else { return false }
        switch page {
        case .verification(let challenge):
            if challenge.usesCode && !isTimeoutPaused {
                // A service request can itself lead to a new device challenge.
                // A successful return to the account may then open the list again.
                requestedList = false
                requestedLegacyList = false
            }
            verify(challenge)
            return true
        case .login(_, true) where submitted || lastHTTPCode == 403:
            verify(.security)
            return true
        case .login(true, _) where submitted && lastHTTPCode != 403:
            fail("官网账号密码校验", "邮箱或密码不正确，请核对后重试。")
            return false
        default:
            break
        }

        if let status = lastHTTPCode, status >= 400 {
            if status == 404, requestedList, !requestedLegacyList {
                loadLegacyServices(relativeTo: url)
            } else if status == 403 {
                failForbidden()
            } else {
                fail("官网响应", "Bandwagon 暂时无法完成请求（HTTP \(status)），请稍后重试。")
            }
            return false
        }

        switch page {
        case .login:
            if submitted {
                if isTimeoutPaused { return true }
                if observations >= 6 { verify(.continueLogin) }
                return true
            }
            return await submitCredentials(in: view, url: url)
        case .account, .services:
            // A navigation bar alone is insufficient. Let the page settle, giving
            // delayed device prompts priority over the surrounding account shell.
            guard observations >= (isTimeoutPaused ? 3 : 2) else { return true }
            credentials = nil
            submitted = true
            if case .account = page {
                progress("正在读取主机列表…")
                if !requestedList, let list = URL(string: "/services", relativeTo: url)?.absoluteURL {
                    requestedList = true
                    load(list)
                } else if !requestedLegacyList {
                    loadLegacyServices(relativeTo: url)
                } else {
                    failList()
                }
                return false
            }
            if case .services(let available, let hasRows) = page {
                if available {
                    progress("正在读取主机列表…")
                    return await readServices(in: view, url: url)
                }
                guard observations >= 5 else { return true }
                if hasRows {
                    fail("读取主机列表", "官网已显示主机，但未提供可用的导出入口。请切换到「API 密钥」连接。")
                } else if !requestedLegacyList {
                    loadLegacyServices(relativeTo: url)
                } else {
                    failList()
                }
            }
            return false
        case .unknown:
            if !isTimeoutPaused, observations >= 6 {
                if requestedList || requestedLegacyList {
                    failList()
                    return false
                }
                verify(.continueLogin)
            }
            return true
        case .verification:
            return true
        }
    }

    private func failForbidden() {
        if requestedList || requestedLegacyList || reviewingExport || route == "/services" {
            fail("读取主机列表", "官网拒绝读取主机列表（HTTP 403）。请稍后重试或使用「API 密钥」。")
        } else if isTimeoutPaused {
            fail("登录验证", "官网拒绝了验证请求（HTTP 403）。请重新登录或使用「API 密钥」。")
        } else if submitted {
            fail("提交账号", "官网拒绝了登录请求（HTTP 403）。请稍后重试或使用「API 密钥」。")
        } else {
            fail("打开登录页", "登录页拒绝访问（HTTP 403），尚未提交账号和密码。请检查网络或使用「API 密钥」。")
        }
    }

    private func submitCredentials(in view: WKWebView, url: URL) async -> Bool {
        guard let credentials else {
            verify(.continueLogin)
            return true
        }
        self.credentials = nil
        submitted = true
        progress("正在登录 Bandwagon…")
        let result = try? await view.callAsyncJavaScript(
            BandwagonLoginDocument.submitLogin,
            arguments: ["expectedOrigin": Self.origin(url), "loginEmail": credentials.email, "loginPassword": credentials.password],
            in: nil, contentWorld: .defaultClient
        ) as? String
        guard !Task.isCancelled, view === webView, !view.isLoading else { return false }
        switch result {
        case "captcha": verify(.security)
        case "submitted", "changed": break
        default: verify(.continueLogin)
        }
        return true
    }

}

// MARK: - Authenticated service discovery

extension BandwagonWebAuthCoordinator {
    private static func origin(_ url: URL) -> String {
        var origin = "\(url.scheme ?? "")://\(url.host ?? "")"
        if let port = url.port, port != 443 { origin += ":\(port)" }
        return origin
    }

    private func loadLegacyServices(relativeTo url: URL) {
        guard let legacy = URL(string: "/clientarea.php?action=products", relativeTo: url)?.absoluteURL else {
            failList()
            return
        }
        requestedLegacyList = true
        load(legacy)
    }

    private func failList() {
        fail("识别主机列表", "未能识别 Bandwagon 的主机列表。请重试或切换到「API 密钥」。")
    }

    private func readServices(in view: WKWebView, url: URL) async -> Bool {
        route = "/services/export"
        lastHTTPCode = nil
        do {
            let raw = try await view.callAsyncJavaScript(
                BandwagonLoginDocument.readServices, arguments: ["expectedOrigin": Self.origin(url)],
                in: nil, contentWorld: .defaultClient
            ) as? [String: Any]
            guard !Task.isCancelled, view === webView, !view.isLoading else { return false }
            if raw?["changed"] as? Bool == true { return true }
            lastHTTPCode = raw?["status"] as? Int
            if let review = raw?["review"] as? String, let next = URL(string: review), allows(next),
               Self.origin(next) == Self.origin(url), !reviewingExport {
                reviewingExport = true
                load(next)
                return false
            }
            if let status = lastHTTPCode, status >= 400 {
                fail("读取主机列表", "官网未能导出主机列表（HTTP \(status)），请稍后重试或使用「API 密钥」。")
            } else if let csv = raw?["csv"] as? String {
                processExport(csv)
            } else {
                failList()
            }
        } catch {
            guard !Task.isCancelled, view === webView, !view.isLoading else { return false }
            fail("读取主机列表", "未能下载主机列表，请检查网络后重试。", error)
        }
        return false
    }

    private func processExport(_ csv: String) {
        switch BandwagonCSVExportParser.parse(csv) {
        case .active(let options):
            endBrowsing()
            ConnectionDiagnostics.clear(for: "Bandwagon")
            services = options
            if options.count == 1, options.first?.apiKey != nil {
                phase = .ready
            } else {
                phase = .choosingHost(options.map(\.host))
            }
        case .allServicesTerminated:
            fail("筛选在用主机", "官网返回的主机均已停用。请在 Bandwagon 官网确认服务状态。")
        case .empty:
            fail("读取主机列表", "官网返回了空的主机列表。请确认登录的是购买主机时使用的账号。")
        case .unexpectedHeader, .malformed, .notCSV:
            failList()
        }
    }

    /// Consume once. Never publish service keys through ObservableObject.
    func takeService(id: String? = nil) -> BandwagonService? {
        let selected: BandwagonService?
        switch phase {
        case .ready: selected = services.first
        case .choosingHost: selected = services.first { $0.host.id == id }
        default: return nil
        }
        guard let selected else { return nil }
        destroySession()
        return selected
    }
}
