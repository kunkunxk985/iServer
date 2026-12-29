import CFNetwork
import Darwin
import Foundation

/// Sanitized connection diagnostic snapshot for one-click troubleshooting copy.
///
/// Outputs strictly:
/// `应用版本 + 失败阶段 + 命中路由 + HTTP 状态码 + 是否走代理`
/// and runs a mandatory redaction pass stripping passwords, IPv4/IPv6 addresses,
/// VEIDs, emails, hostnames, and `private_...` API keys.
struct ConnectionDiagnosticRecord: Equatable, Sendable {
    var service: String
    var appVersion: String
    var stage: String
    var route: String
    var httpStatus: String
    var proxyStatus: String

    func formattedSummary(extraSecrets: [String] = []) -> String {
        let raw = [
            "应用版本: \(appVersion)",
            "服务模块: \(service)",
            "失败阶段: \(stage)",
            "命中路由: \(ConnectionDiagnostics.sanitizeRoute(route))",
            "HTTP 状态码: \(httpStatus)",
            "是否走代理: \(proxyStatus)",
        ].joined(separator: "\n")
        return ConnectionDiagnostics.redact(raw, extraSecrets: extraSecrets)
    }
}

enum ConnectionDiagnostics {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var latestByService: [String: ConnectionDiagnosticRecord] = [:]

    static var currentAppVersionLabel: String {
        let short = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
        if let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String, !build.isEmpty {
            return "iServer v\(short) (\(build))"
        }
        return "iServer v\(short)"
    }

    static func record(
        service: String,
        stage: String,
        route: String,
        httpCode: Int? = nil,
        error: Error? = nil,
        viaFakeIP: Bool = false
    ) -> ConnectionDiagnosticRecord {
        let statusLabel = formatHTTPStatus(httpCode: httpCode, error: error)
        let proxyLabel = detectProxyStatus(viaFakeIP: viaFakeIP)
        let entry = ConnectionDiagnosticRecord(
            service: service,
            appVersion: currentAppVersionLabel,
            stage: stage,
            route: sanitizeRoute(route),
            httpStatus: statusLabel,
            proxyStatus: proxyLabel
        )
        lock.lock()
        latestByService[service] = entry
        lock.unlock()
        return entry
    }

    static func latest(for service: String) -> ConnectionDiagnosticRecord? {
        lock.lock()
        defer { lock.unlock() }
        return latestByService[service]
    }

    static func clear(for service: String) {
        lock.lock()
        latestByService.removeValue(forKey: service)
        lock.unlock()
    }

    /// Normalizes a URL or path down to a hostless, query-value-free route template.
    static func sanitizeRoute(_ rawRoute: String) -> String {
        let trimmed = rawRoute.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/" }

        var pathOnly = trimmed
        var actionQuery: String?

        if let components = URLComponents(string: trimmed),
           components.scheme != nil || components.host != nil {
            pathOnly = components.path.isEmpty ? "/" : components.path
            if let items = components.queryItems {
                let safeItems = items.compactMap { item -> String? in
                    let key = item.name.lowercased()
                    // Keep only static WHMCS route selectors (`action=products`, `mode=api`), never IDs or keys.
                    if (key == "action" || key == "mode"),
                       let val = item.value,
                       val.allSatisfy({ $0.isASCII && $0.isLetter }) {
                        return "\(key)=\(val)"
                    }
                    return nil
                }
                if !safeItems.isEmpty {
                    actionQuery = safeItems.joined(separator: "&")
                }
            }
        } else if let qIndex = pathOnly.firstIndex(of: "?") {
            let queryPart = String(pathOnly[pathOnly.index(after: qIndex)...])
            pathOnly = String(pathOnly[..<qIndex])
            let pairs = queryPart.split(separator: "&")
            var safe: [String] = []
            for pair in pairs {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    let k = kv[0].lowercased()
                    let v = String(kv[1])
                    if (k == "action" || k == "mode"), v.allSatisfy({ $0.isASCII && $0.isLetter }) {
                        safe.append("\(k)=\(v)")
                    }
                }
            }
            if !safe.isEmpty {
                actionQuery = safe.joined(separator: "&")
            }
        }

        if !pathOnly.hasPrefix("/") {
            pathOnly = "/" + pathOnly
        }

        // A panel's webBasePath may itself be a private, randomly generated string.
        if let panel = pathOnly.range(of: "/panel/api/") {
            pathOnly = String(pathOnly[panel.lowerBound...])
        }
        // Strip trailing client identifiers in 3X-UI client write endpoints.
        for prefix in ["/panel/api/clients/get/", "/panel/api/clients/update/", "/panel/api/clients/resetTraffic/"] {
            if pathOnly.hasPrefix(prefix) {
                pathOnly = prefix + ":client"
            }
        }

        // Scrub any numeric ID segment (4+ digits) inside path components.
        let cleanedSegments = pathOnly.split(separator: "/", omittingEmptySubsequences: true).map { seg -> String in
            let s = String(seg)
            if s.count >= 4 && s.allSatisfy(\.isNumber) {
                return ":id"
            }
            return s
        }
        let rebuilt = "/" + cleanedSegments.joined(separator: "/")
        if let actionQuery {
            return "\(rebuilt)?\(actionQuery)"
        }
        return rebuilt
    }

    static func formatHTTPStatus(httpCode: Int?, error: Error?) -> String {
        if let httpCode, httpCode > 0 {
            return "HTTP \(httpCode)"
        }
        guard let error else {
            return "无 HTTP 响应"
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut:
                return "无响应 (超时 -1001)"
            case NSURLErrorNotConnectedToInternet:
                return "无响应 (网络离线 -1009)"
            case NSURLErrorCannotConnectToHost:
                return "无响应 (端口不可达 -1004)"
            case NSURLErrorNetworkConnectionLost:
                return "无响应 (连接中断 -1005)"
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return "无响应 (DNS 解析失败 \(nsError.code))"
            case -1206 ... -1200:
                return "TLS 握手失败 (\(nsError.code))"
            default:
                return "网络错误 (\(nsError.code))"
            }
        }
        return "应用层校验未通过"
    }

    /// Inspects macOS system proxy settings without emitting any proxy hostname, port, or IP.
    static func detectProxyStatus(viaFakeIP: Bool = false, proxyDict: [String: Any]? = nil) -> String {
        if viaFakeIP {
            return "是 (TUN / Fake-IP 代理)"
        }
        let settings: [String: Any]
        if let proxyDict {
            settings = proxyDict
        } else if let unmanaged = CFNetworkCopySystemProxySettings(),
                  let dict = unmanaged.takeRetainedValue() as? [String: Any] {
            settings = dict
        } else {
            return "否 (直连)"
        }

        let httpOn = (settings["HTTPEnable"] as? Int ?? 0) != 0
        let httpsOn = (settings["HTTPSEnable"] as? Int ?? 0) != 0
        let socksOn = (settings["SOCKSEnable"] as? Int ?? 0) != 0
        let pacOn = (settings["ProxyAutoConfigEnable"] as? Int ?? 0) != 0
        if httpOn || httpsOn || socksOn || pacOn {
            return "是 (系统代理已开启)"
        }
        return "否 (直连)"
    }

    /// Hard privacy scrubber guaranteeing zero password, IP, VEID, email, or API key leakage.
    static func redact(_ input: String, extraSecrets: [String] = []) -> String {
        var output = input

        // 1. Exact caller-provided secrets (passwords, VEID, API key, panel URL/host, username).
        let secrets = extraSecrets.flatMap { secret -> [String] in
            let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            return [value, URL(string: value)?.host ?? ""].filter { $0.count >= 3 }
        }
        for value in Set(secrets).sorted(by: { $0.count > $1.count }) {
            output = output.replacingOccurrences(of: value, with: "[已脱敏]")
        }

        // 2. Bandwagon private API keys (`private_...`).
        output = output.replacingOccurrences(
            of: #"private_[A-Za-z0-9_-]{6,}"#,
            with: "[已脱敏密钥]",
            options: .regularExpression
        )

        // 3. Email addresses.
        output = output.replacingOccurrences(
            of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            with: "[已脱敏邮箱]",
            options: .regularExpression
        )

        // Validate candidate literals with inet_pton so a clock such as
        // 12:34:56 is preserved. IPv4-mapped IPv6 must be considered first.
        let candidates = output.matches(of: /\[[0-9A-Fa-f:.]+(?:%[\w.]+)?\](?::[0-9]+)?|[0-9A-Fa-f:]*:[0-9A-Fa-f:.]+(?:%[\w.]+)?/)
        for match in candidates.reversed() {
            let literal = match.output.split(separator: "]").first?.drop(while: { $0 == "[" })
            let host = literal?.split(separator: "%").first.map(String.init) ?? ""
            let dots = match.output.reversed().prefix(while: { $0 == "." }).count
            var address = in6_addr()
            if inet_pton(AF_INET6, host.trimmingCharacters(in: CharacterSet(charactersIn: ".")), &address) == 1 {
                output.replaceSubrange(match.range, with: "[已脱敏IP]" + String(repeating: ".", count: dots))
            }
        }

        // IPv4 literals, including proxy addresses.
        output = output.replacingOccurrences(
            of: #"\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b"#,
            with: "[已脱敏IP]",
            options: .regularExpression
        )

        // 6. Standalone 5–12 digit numeric identifiers (VEIDs) that are not negative URLError codes or build numbers in parentheses.
        output = output.replacingOccurrences(
            of: #"(?<![-\w(])\d{5,12}(?![)\w])"#,
            with: "[已脱敏ID]",
            options: .regularExpression
        )

        return output
    }
}
