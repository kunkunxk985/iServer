#if canImport(IServerRegressionCore)
@testable import IServerRegressionCore
#endif
import AppKit
import Foundation
import WebKit

@main
struct BandwagonAuthRegression {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared

        // 1. Header-mapped anti-fragile CSV parsing (zero hardcoded column indices)
        verifyHeaderMappedCSVParsing()

        // 2. Sanitized one-click connection diagnostics (strictly zero password/IP/VEID/key leakage)
        verifySanitizedDiagnostics()

        // 3. Exponential backoff transient recovery ladder & hard retry cap
        verifyTransientBackoffSchedule()

        verifyLoginPolicy()
        guard let argument = CommandLine.arguments.dropFirst().first, let port = Int(argument) else {
            fail("Run through Tests/bwh_auth_fixture.py")
        }
        // Each scenario owns a non-persistent view and separate server counters.
        // Overlap independent page waits, leaving all WebKit calls on MainActor.
        async let verification: Void = verifyChallenges(port: port)
        async let cancellation: Void = verifyRecovery(port: port)
        async let discovery: Void = verifyServiceDiscovery(port: port)
        _ = try await (verification, cancellation, discovery)
        print("PASS login policy, live WebKit device verification, retry, cancellation, service discovery and selection")
    }

    private static func verifyHeaderMappedCSVParsing() {
        let shuffledCSV = """
        <html><body><pre>API_KEY,IS_2FA_ENABLED,HOSTNAME,IS_TERMINATED,VEID,PRIMARY_IP
        private_OldTerminatedKey111111111111,0,"old-host, us-west",1,1000999,198.51.100.10
        private_ValidActiveKey22222222222222,1,"prod-host, ca-gia",0,2088776,203.0.113.55</pre></body></html>
        """
        require(
            BandwagonCSVExportParser.parse(shuffledCSV) == .active([BandwagonService(
                host: BandwagonHost(id: "2088776", name: "prod-host, ca-gia", hasKey: true),
                apiKey: "private_ValidActiveKey22222222222222"
            )]),
            "CSV parser must map VEID/IS_TERMINATED/API_KEY by header name and skip IS_TERMINATED=1"
        )

        let onlyTerminated = """
        VEID,VM_TYPE,HOSTNAME,PRIMARY_IP,IS_TERMINATED,IS_2FA_ENABLED,API_KEY
        1000999,kvm,cancelled.local,,1,0,private_TerminatedOnlyKey1234567890
        """
        require(
            BandwagonCSVExportParser.parse(onlyTerminated) == .allServicesTerminated,
            "CSV parser must return .allServicesTerminated when every host has IS_TERMINATED=1"
        )

        let emptyKeyCSV = """
        VEID,VM_TYPE,HOSTNAME,PRIMARY_IP,IS_TERMINATED,IS_2FA_ENABLED,API_KEY
        1928374,kvm,active-no-key,203.0.113.12,0,0,
        """
        require(
            BandwagonCSVExportParser.parse(emptyKeyCSV) == .active([BandwagonService(host: BandwagonHost(id: "1928374", name: "active-no-key", hasKey: false), apiKey: nil)]),
            "A host without an API key should still be selectable for manual connection"
        )

        let driftedHeader = """
        VEID,VM_TYPE,HOSTNAME,PRIMARY_IP,IS_TERMINATED
        1928374,kvm,active,203.0.113.12,0
        """
        require(BandwagonCSVExportParser.parse(driftedHeader) == .unexpectedHeader, "Detect changed headers")
        let header = "VEID,IS_TERMINATED,API_KEY"
        require(BandwagonCSVExportParser.parse(header) == .empty, "Header-only export")
        require(BandwagonCSVExportParser.parse(header + "\n123456,unknown,") == .malformed, "Unknown state")
        require(BandwagonCSVExportParser.parse(header + ",VEID") == .unexpectedHeader, "Repeated header")
        require(BandwagonCSVExportParser.parse(header + "\n123456,0,\n123456,0,") == .malformed, "Duplicate VEID")

        require(
            BandwagonCSVExportParser.parse("<html><body>Client Area Login</body></html>") == .notCSV,
            "Non-CSV HTML must return .notCSV"
        )
    }

    private static func verifySanitizedDiagnostics() {
        let privateRoute = ConnectionDiagnostics.sanitizeRoute(
            "https://example.test/secret-base/panel/api/clients/resetTraffic/somebody?key=test")
        require(privateRoute == "/panel/api/clients/resetTraffic/:client", "Custom panel path should be private")
        let scrubbed = ConnectionDiagnostics.redact(
            "12:34:56 ::1 [fe80::abcd%en0]:2053 2001:db8::1 ::ffff:192.0.2.1 overlap-secret ::1.",
            extraSecrets: ["overlap", "overlap-secret"])
        require(scrubbed == "12:34:56 [已脱敏IP] [已脱敏IP] [已脱敏IP] [已脱敏IP] [已脱敏] [已脱敏IP].",
                "IPv6 variants must be private without hiding clock times or leaving suffixes")
        let dirtyRoute = "/panel/api/clients/update/alice@example.com?api_key=private_SecretKey1234567890123456&veid=1849201&action=products"
        let record = ConnectionDiagnosticRecord(
            service: "Bandwagon",
            appVersion: "iServer v0.1.0 (1)",
            stage: "KiwiVM 接口请求 (198.18.0.16 -> 203.0.113.99, user alice@example.com, key private_SecretKey1234567890123456, veid 1849201)",
            route: dirtyRoute,
            httpStatus: "HTTP 403",
            proxyStatus: ConnectionDiagnostics.detectProxyStatus(viaFakeIP: true)
        )
        let summary = record.formattedSummary(extraSecrets: [
            "MySuperS3cretPassword!",
            "1849201",
            "private_SecretKey1234567890123456",
            "secret-panel-host.internal",
        ])

        for requiredField in ["应用版本:", "失败阶段:", "命中路由:", "HTTP 状态码: HTTP 403", "是否走代理: 是"] {
            require(summary.contains(requiredField), "Diagnostic summary missing field: \(requiredField)\n\(summary)")
        }
        for forbidden in [
            "MySuperS3cretPassword!",
            "203.0.113.99",
            "198.18.0.16",
            "alice@example.com",
            "1849201",
            "private_SecretKey",
            "secret-panel-host.internal",
        ] {
            require(!summary.contains(forbidden), "Diagnostic summary leaked sensitive token '\(forbidden)':\n\(summary)")
        }
    }

    private static func verifyTransientBackoffSchedule() {
        let d0 = AppModel.transientRetryDelay(forAttempt: 0)
        let d1 = AppModel.transientRetryDelay(forAttempt: 1)
        let d2 = AppModel.transientRetryDelay(forAttempt: 2)
        let d3 = AppModel.transientRetryDelay(forAttempt: 3)
        let d4 = AppModel.transientRetryDelay(forAttempt: 4)
        guard let d0, let d1, let d2, let d3 else {
            fail("Expected 4 bounded exponential backoff attempts")
        }
        require(d0 < d1 && d1 < d2 && d2 < d3 && d3 <= 30.0, "Backoff delays must increase monotonically")
        require(d4 == nil, "Transient auto-recovery must cap at 4 attempts to avoid infinite request loops")
    }

    @MainActor
    private static func verifyLoginPolicy() {
        let page = BandwagonLoginPage(["email": true, "services": true, "account": true, "exportAvailable": true])
        require(page == .verification(.email), "Email challenge must take precedence over service links")
        require(BandwagonLoginPage(["twoFactor": true, "login": true]) == .verification(.authenticator), "TOTP first")
        require(BandwagonLoginPage(["captcha": true, "account": true]) == .verification(.security), "Captcha first")
        let coordinator = BandwagonWebAuthCoordinator()
        require(coordinator.webView == nil, "No network or browser on startup")
        require(coordinator.loginURL.absoluteString == "https://bwh81.net/clientarea.php"
                && coordinator.allows(coordinator.loginURL), "Keep the working 0.1.0 entry point")
        require(!coordinator.allows(URL(string: "https://bandwagonhost.com/clientarea.php")!),
                "Do not silently switch credential destinations")
        for address in ["http://bandwagonhost.com", "https://bandwagonhost.com.example.invalid",
                        "https://user@bwh81.net", "http://127.0.0.1:8080", "https://bwh89.net:8443"] {
            require(!coordinator.allows(URL(string: address)!), "Invalid login origin")
        }
        var password = "test"
        coordinator.startLogin(email: " ", password: &password)
        require(password.isEmpty && coordinator.webView == nil, "Invalid attempt retains no password or browser")
    }

    @MainActor
    private static func start(_ scenario: String, port: Int) -> BandwagonWebAuthCoordinator {
        let url = URL(string: "http://127.0.0.1:\(port)/clientarea.php?scenario=\(scenario)")!
        let coordinator = BandwagonWebAuthCoordinator(loginURL: url)
        var input = "fixture-password"
        coordinator.startLogin(email: "tester@example.test", password: &input)
        require(input.isEmpty && !coordinator.isTimeoutPaused, "Clear password and arm timeout at login")
        return coordinator
    }

    @MainActor
    private static func verifyChallenges(port: Int) async throws {
        for scenario in ["classic", "classic-header", "classic-note", "classic-wait",
                         "simple", "retry", "totp", "delayed", "spa", "late", "split", "multiple", "challenge-403"] {
            let auth = start(scenario, port: port)
            let expected: BandwagonVerification = scenario == "totp" ? .authenticator : .email
            try await waitFor(scenario, auth) { auth.phase == .verificationRequired(expected) }
            require(auth.isTimeoutPaused && auth.webView != nil, "Verification must keep the original page and pause timeout")
            try await waitFor("native code input for " + scenario, auth) { auth.codeStatus == .available }
            if scenario == "retry" {
                try await submitFixture(auth, valid: false)
                try await waitFor("rejected code", auth) { auth.codeStatus == .invalid }
                try await Task.sleep(for: .milliseconds(800))
                require(auth.isTimeoutPaused && auth.lastDiagnostic == nil, "Wrong code must leave retry available")
            }
            try await submitFixture(auth, valid: true)
            if scenario == "multiple" {
                try await waitFor("host picker", auth) {
                    if case .choosingHost = auth.phase { return true }
                    return false
                }
                guard case .choosingHost(let hosts) = auth.phase else { fail("Missing host picker") }
                require(hosts.map(\.id) == ["2468135", "7654321", "7162534"], "Keep active services in order")
                require(!hosts[2].hasKey && auth.webView == nil, "Missing key host needs manual connection")
                require(auth.takeService(id: "1111111") == nil, "Cannot select terminated service")
                require(auth.takeService(id: "7654321")?.host.name == "another", "User selection must win")
            } else {
                try await expectReady(scenario, auth)
            }
            require(auth.takeService() == nil, "Credentials must be consumed just once")
        }
    }

    @MainActor
    private static func verifyRecovery(port: Int) async throws {
        for scenario in ["expired", "consent", "external-code"] {
            let auth = start(scenario, port: port)
            let expected: BandwagonCodeStatus = scenario == "expired" ? .expired : .webpage
            try await waitFor(scenario, auth) { auth.codeStatus == expected }
            require(!auth.codeStatus.acceptsInput && auth.isTimeoutPaused, "Preserve provider-only verification")
            auth.cancelVerification()
        }

        let unknown = start("unrecognized", port: port)
        try await waitFor("post-code review", unknown) { unknown.codeStatus == .available }
        try await submitFixture(unknown, valid: true)
        try await waitFor("unrecognized landing page", unknown) { unknown.codeStatus == .review }
        require(unknown.isTimeoutPaused && !unknown.codeStatus.acceptsInput, "Keep manual review without asking for another code")
        unknown.destroySession()

        let overlay = start("overlay", port: port)
        try await waitFor("visible overlay", overlay) { overlay.codeStatus == .available }
        try await Task.sleep(for: .seconds(2))
        require(overlay.isTimeoutPaused && overlay.codeStatus == .webpage, "Removing a prompt does not confirm login")
        overlay.destroySession()

        let cancelled = start("cancel", port: port)
        try await waitFor("cancel", cancelled) { cancelled.isTimeoutPaused }
        let oldView = cancelled.webView
        cancelled.cancelVerification()
        require(cancelled.phase == .idle && !cancelled.isTimeoutPaused, "Cancel must return to idle")
        require(cancelled.webView == nil && oldView?.navigationDelegate == nil, "Late callbacks must be detached")
        var wrong = "wrong"
        cancelled.startLogin(email: "tester@example.test", password: &wrong)
        try await waitFor("wrong password", cancelled, expectingFailure: true) { cancelled.lastDiagnostic != nil }
        guard case .failed(let error) = cancelled.phase else { fail("Missing failed phase") }
        require(error.contains("邮箱或密码不正确"), "Password failure should not mention services")
        require(cancelled.lastDiagnostic?.route == "/dologin.php", "Unexpected diagnostic route")
        require(cancelled.webView == nil && wrong.isEmpty, "Failed attempt must discard the browser")

        for scenario in ["logout-only", "shell", "external", "captcha"] {
            let auth = start(scenario, port: port)
            try await waitFor(scenario, auth) { auth.isTimeoutPaused }
            if scenario == "captcha" {
                require(auth.phase == .verificationRequired(.security), "Manual CAPTCHA required")
                _ = try await auth.webView?.evaluateJavaScript("document.querySelector('#login').click()")
                try await expectReady(scenario, auth)
            } else {
                require(auth.phase == .verificationRequired(.continueLogin), "Unknown or unsafe page requires review")
                auth.destroySession()
            }
        }
        let humanCheck = start("captcha-403", port: port)
        try await waitFor("403 with a user challenge", humanCheck) {
            humanCheck.phase == .verificationRequired(.security)
        }
        let blank = try await humanCheck.webView?.evaluateJavaScript(
            "document.querySelector('input[type=password]').value.length === 0"
        ) as? Bool
        require(blank == true, "A denied form must never be prefilled")
        humanCheck.cancelVerification()
    }

    @MainActor
    private static func verifyServiceDiscovery(port: Int) async throws {
        for (scenario, stage, route) in [
            ("entry-403", "打开登录页", "/clientarea.php"),
            ("login-form-403", "打开登录页", "/clientarea.php"),
            ("password-403", "提交账号", "/dologin.php"),
            ("code-403", "登录验证", "/account"),
            ("list-403", "读取主机列表", "/services")
        ] {
            let auth = start(scenario, port: port)
            if scenario == "code-403" {
                try await waitFor("enter verification", auth) { auth.codeStatus == .available }
                try await submitFixture(auth, valid: true)
            }
            try await waitFor(scenario, auth, expectingFailure: true) { auth.lastDiagnostic != nil }
            guard case .failed(let message) = auth.phase, let diagnostic = auth.lastDiagnostic else {
                fail("Missing 403 error at \(stage)")
            }
            require(diagnostic.stage == stage && diagnostic.route == route && diagnostic.httpStatus == "HTTP 403",
                    "Wrong HTTP failure stage for \(scenario)")
            require(message.contains("尚未提交") == (stage == "打开登录页"), "Report whether login began")
            require(auth.webView == nil && !auth.isTimeoutPaused, "A plain 403 must end the attempt")
        }

        for scenario in ["form", "legacy", "named-controls"] {
            try await expectReady(scenario, start(scenario, port: port))
        }
        for scenario in ["no-export", "malformed", "forbidden", "external-export"] {
            let auth = start(scenario, port: port)
            try await waitFor(scenario, auth, expectingFailure: true) { auth.lastDiagnostic != nil }
            guard case .failed(let message) = auth.phase else { fail("Missing list diagnostic") }
            require(!message.contains("已停用") && !message.contains("空的主机"), "Unrecognized list must not mean no VPS")
            if scenario == "no-export" { require(message.contains("已显示主机"), "Acknowledge existing VPS") }
            if scenario == "forbidden" { require(auth.lastDiagnostic?.httpStatus == "HTTP 403", "Use observed status") }
        }
    }

    @MainActor
    private static func expectReady(_ scenario: String, _ auth: BandwagonWebAuthCoordinator) async throws {
        try await waitFor(scenario, auth) { auth.phase == .ready }
        require(auth.webView == nil && !auth.isTimeoutPaused, "Finish must discard verification session")
        let service = auth.takeService()
        require(service?.host.id == "2468135" && service?.apiKey == "private_ActiveFixtureKey9876543210abcdef",
                "Wrong service after \(scenario)")
    }

    @MainActor
    private static func submitFixture(_ auth: BandwagonWebAuthCoordinator, valid: Bool) async throws {
        guard let view = auth.webView, view.url?.host == "127.0.0.1" else { fail("Fixture only") }
        var code = valid ? "654 321" : "wrong"
        auth.submitCode(&code)
        require(code.isEmpty && auth.codeStatus == .checking, "Clear native input and lock duplicate submissions")
        var duplicate = "unused"
        auth.submitCode(&duplicate)
        require(duplicate.isEmpty && auth.codeStatus == .checking, "Ignore a second submit while awaiting the provider")
    }

    @MainActor
    private static func waitFor(_ label: String, _ auth: BandwagonWebAuthCoordinator,
                                expectingFailure: Bool = false, until: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(9)
        while ContinuousClock.now < deadline {
            if await until() { return }
            if !expectingFailure, case .failed(let message) = auth.phase { fail("\(label) failed: \(message)") }
            pumpWebKit()
            try await Task.sleep(for: .milliseconds(35))
        }
        fail("Timed out: \(label), phase \(auth.phase)")
    }

    @MainActor
    private static func pumpWebKit() {
        CFRunLoopRunInMode(.defaultMode, 0.02, false)
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL \(message)")
        exit(1)
    }
}
