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

        // 4. Deterministic Email 2FA state machine: password zeroing, timeout pause on 2FA,
        //    post-2FA resume -> header-mapped CSV extraction, cancel cleanup, and boundary errors
        try await verifyCoordinatorEmail2FAAndBoundaryFlow()

        // 5. End-to-end live WKWebView + local HTTP server Email 2FA flow whenever out-of-process
        //    WebKit XPC is permitted by the host runner (e.g. non-nested-sandbox Terminal or CI).
        if CommandLine.arguments.count > 1,
           let port = Int(CommandLine.arguments[1]),
           await canSpawnWebKitXPC() {
            try await verifyLiveWebKitEmail2FAAndCancelFlow(port: port)
        }

        print("PASS header-mapped CSV parser, sanitized diagnostics, exponential backoff, and Email 2FA pause/resume/wipe")
    }

    private static func verifyHeaderMappedCSVParsing() {
        let shuffledCSV = """
        <html><body><pre>API_KEY,IS_2FA_ENABLED,HOSTNAME,IS_TERMINATED,VEID,PRIMARY_IP
        private_OldTerminatedKey111111111111,0,"old-host, us-west",1,1000999,198.51.100.10
        private_ValidActiveKey22222222222222,1,"prod-host, ca-gia",0,2088776,203.0.113.55</pre></body></html>
        """
        require(
            BandwagonCSVExportParser.parse(shuffledCSV) == .activeCredentials(
                veid: "2088776",
                apiKey: "private_ValidActiveKey22222222222222"
            ),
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
            BandwagonCSVExportParser.parse(emptyKeyCSV) == .activeServiceMissingAPIKey(veid: "1928374"),
            "CSV parser must surface .activeServiceMissingAPIKey when active VPS has empty API_KEY"
        )

        let driftedHeader = """
        VEID,VM_TYPE,HOSTNAME,PRIMARY_IP,IS_TERMINATED
        1928374,kvm,active,203.0.113.12,0
        """
        if case .unexpectedHeader(let cols) = BandwagonCSVExportParser.parse(driftedHeader) {
            require(cols.contains("VEID") && !cols.contains("API_KEY"), "unexpectedHeader must list actual columns")
        } else {
            fail("CSV parser must report .unexpectedHeader when API_KEY column is absent")
        }

        require(
            BandwagonCSVExportParser.parse("<html><body>Client Area Login</body></html>") == .notCSV,
            "Non-CSV HTML must return .notCSV"
        )
    }

    private static func verifySanitizedDiagnostics() {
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
    private static func verifyCoordinatorEmail2FAAndBoundaryFlow() async throws {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.port = 9
        comps.path = "/clientarea.php"
        let coordinator = BandwagonWebAuthCoordinator(loginMirrors: [comps.url!])

        // Verify isVisibleInput is present in coordinator JS so hidden username fields on Email 2FA pages never mask 2FA
        let coordinatorSource = try String(
            contentsOfFile: "Sources/iServer/Views/Pages/Settings/BandwagonWebAuthCoordinator.swift",
            encoding: .utf8
        )
        require(
            coordinatorSource.contains("function isVisibleInput(el)") &&
            coordinatorSource.contains("userCandidates.some(isVisibleInput)"),
            "Coordinator JS must ignore <input type='hidden' name='username'> on WHMCS Email 2FA pages"
        )

        var password = "correct-horse-battery"
        coordinator.startLogin(email: "tester@example.com", password: &password)
        require(password.isEmpty, "startLogin must immediately zero caller's inout password buffer")
        require(!coordinator.isTimeoutPaused, "Timeout must start armed before 2FA")

        // Step A: Login form detected -> fills & transitions to authenticating
        await coordinator.handleClientAreaSnapshot(
            ["hasLoginForm": true],
            currentURL: "/clientarea.php"
        )
        if case .authenticating = coordinator.phase {} else {
            fail("Expected .authenticating after submitting login form, got \(coordinator.phase)")
        }

        // Step B: Email 2FA challenge -> must transition to .verificationRequired and PAUSE timeout
        await coordinator.handleClientAreaSnapshot(
            [
                "hasTwoFactor": true,
                "isEmailTwoFactor": true,
                "hasLoginForm": false,
                "isLoggedIn": false,
            ],
            currentURL: "/dologin.php"
        )
        if case .verificationRequired(let hint) = coordinator.phase {
            require(hint.contains("验证码") && hint.contains("暂停"), "Email 2FA hint must explain paused timeout: \(hint)")
        } else {
            fail("Expected .verificationRequired on Email 2FA challenge, got \(coordinator.phase)")
        }
        require(coordinator.isTimeoutPaused, "Timeout timer MUST pause while waiting for user Email 2FA input")

        // Step C: User submits 2FA -> lands on /services with shuffled CSV export -> resumes & extracts active host
        let post2FAShuffledCSV = """
        API_KEY,HOSTNAME,IS_TERMINATED,PRIMARY_IP,VEID
        private_TerminatedKeyShouldNeverBePicked1234,"old-box, archived",1,198.51.100.9,1111111
        private_ActiveFixtureKey9876543210abcdef,"us-ca, prod-node",0,203.0.113.88,2468135
        """
        await coordinator.handleClientAreaSnapshot(
            [
                "isLoggedIn": true,
                "onStandaloneServices": true,
                "exportHttpStatus": 200,
                "fetchedCsvRoute": "/services/export-keys",
                "fetchedCsvPayload": post2FAShuffledCSV,
            ],
            currentURL: "/services"
        )
        require(
            coordinator.phase == .extracted(veid: "2468135", apiKey: "private_ActiveFixtureKey9876543210abcdef"),
            "Expected active host extraction after 2FA, got \(coordinator.phase)"
        )
        require(!coordinator.isTimeoutPaused, "Timeout pause flag must clear after extraction completes")

        // Step D: Cancel / close modal during Email 2FA -> must clear paused timeout and wipe session
        var pwd2 = "correct-horse-battery"
        coordinator.startLogin(email: "tester@example.com", password: &pwd2)
        await coordinator.handleClientAreaSnapshot(
            ["hasTwoFactor": true, "isEmailTwoFactor": true],
            currentURL: "/dologin.php"
        )
        require(coordinator.isTimeoutPaused, "Timeout must pause on second 2FA run")
        coordinator.destroySession()
        require(!coordinator.isTimeoutPaused, "destroySession() during 2FA must reset paused timeout state")

        // Step E: Wrong password boundary -> straight Chinese message + sanitized diagnostic on /dologin.php
        var badPwd = "wrong-pass"
        coordinator.startLogin(email: "tester@example.com", password: &badPwd)
        await coordinator.handleClientAreaSnapshot(["hasLoginForm": true], currentURL: "/clientarea.php")
        await coordinator.handleClientAreaSnapshot(
            ["hasLoginForm": true, "hasLoginError": true, "alertMessage": "Login Details Incorrect"],
            currentURL: "/dologin.php"
        )
        if case .failed(let msg) = coordinator.phase {
            require(msg.contains("邮箱或密码不正确"), "Wrong password error message drifted: \(msg)")
        } else {
            fail("Expected .failed on wrong password, got \(coordinator.phase)")
        }
        require(coordinator.lastDiagnostic?.route == "/dologin.php", "Wrong password diagnostic must record /dologin.php")
        coordinator.destroySession()
    }

    @MainActor
    private static func canSpawnWebKitXPC() async -> Bool {
        final class ProbeNav: NSObject, WKNavigationDelegate {
            var finished = false
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
            func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finished = true }
        }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 80, height: 80), configuration: cfg)
        let nav = ProbeNav()
        wv.navigationDelegate = nav
        wv.loadHTMLString("<html><body>ok</body></html>", baseURL: nil)
        let deadline = Date().addingTimeInterval(1.0)
        while !nav.finished && Date() < deadline {
            pumpMainRunLoop(0.04)
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nav.finished
    }

    @MainActor
    private static func verifyLiveWebKitEmail2FAAndCancelFlow(port: Int) async throws {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.port = port
        comps.path = "/clientarea.php"
        guard let loginURL = comps.url else { fail("Could not construct loopback URL") }
        let coordinator = BandwagonWebAuthCoordinator(loginMirrors: [loginURL])

        var password = "correct-horse-battery"
        coordinator.startLogin(email: "tester@example.com", password: &password)
        require(password.isEmpty, "startLogin must immediately zero caller's inout password buffer")

        var hit2FA = false
        for _ in 0..<80 {
            pumpMainRunLoop(0.05)
            if case .verificationRequired(let hint) = coordinator.phase {
                require(hint.contains("验证码"), "Email 2FA hint must mention verification code: \(hint)")
                require(coordinator.isTimeoutPaused, "Timeout timer MUST pause while waiting for user Email 2FA input")
                hit2FA = true
                break
            }
            if case .failed(let reason) = coordinator.phase {
                fail("Unexpected failure before Email 2FA: \(reason)")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        require(hit2FA, "Coordinator did not transition to .verificationRequired on Email 2FA page")

        let submit2FA = """
        const otp = document.querySelector('#email-otp');
        const btn = document.querySelector('#verify-btn');
        if (!otp || !btn) return false;
        otp.value = '654321';
        btn.click();
        return true;
        """
        let submitted = (try? await coordinator.webView.callAsyncJavaScript(
            submit2FA,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? Bool) == true
        require(submitted, "Failed to submit Email 2FA form inside inline WKWebView")

        var extractedPair: (String, String)?
        for _ in 0..<80 {
            pumpMainRunLoop(0.05)
            if case .extracted(let veid, let apiKey) = coordinator.phase {
                extractedPair = (veid, apiKey)
                break
            }
            if case .failed(let reason) = coordinator.phase {
                fail("Extraction failed after 2FA submission: \(reason)")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let (veid, apiKey) = extractedPair else {
            fail("Coordinator did not finish extraction after Email 2FA submission (phase=\(coordinator.phase))")
        }
        require(
            veid == "2468135" && apiKey == "private_ActiveFixtureKey9876543210abcdef",
            "Expected active host (2468135) from shuffled CSV, got (\(veid), \(apiKey))"
        )
        require(!coordinator.isTimeoutPaused, "Timeout pause flag must clear upon completion")
        coordinator.destroySession()
    }

    @MainActor
    private static func pumpMainRunLoop(_ seconds: Double) {
        CFRunLoopRunInMode(.defaultMode, seconds, false)
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL \(message)")
        exit(1)
    }
}
