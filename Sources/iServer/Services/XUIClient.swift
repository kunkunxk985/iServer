import Foundation

enum XUIClient {
    static func fetch(_ settings: AppSettings) async throws -> XUIOverview {
        let out = try await withConnection(settings) { base, session, csrf in
            try await overview(base: base, settings: settings, session: session, csrf: csrf)
        }
        ConnectionDiagnostics.clear(for: "3X-UI")
        return out
    }

    /// A connection test must perform a real login, not borrow a session
    /// from the current account or retain an unsaved draft in the cache.
    static func verifyConnection(_ settings: AppSettings) async throws {
        try await withConnection(settings, useCache: false) { base, session, csrf in
            _ = try await inboundsList(base: base, settings: settings, session: session, csrf: csrf)
        }
        try Task.checkCancellation()
        ConnectionDiagnostics.clear(for: "3X-UI")
    }

    static func forgetSession() async {
        await sessionCache.clear()
    }

    // MARK: - Writes

    static func updateClient(_ settings: AppSettings, client: Client, changes: ClientChanges) async throws {
        guard !changes.isEmpty else { return }
        guard let email = client.email, !email.isEmpty else { throw XUIError.missingClientData }
        try await withConnection(settings) { base, session, csrf in
            if changes.totalBytes != nil || changes.expiryTime != nil {
                let raw = try await request(
                    "GET", base: base, path: "/panel/api/clients/get/" + pathComponent(email),
                    settings: settings, session: session, csrf: csrf
                )
                let record = JSONValue.object(JSONValue.object(raw)["client"])
                guard !record.isEmpty, JSONValue.string(record["email"]) == email else {
                    throw XUIError.missingClientData
                }
                var payload = clientPayload(fromRecord: record)
                if let total = changes.totalBytes { payload["totalGB"] = max(0, total) }
                if let expiry = changes.expiryTime { payload["expiryTime"] = expiry }
                if let enable = changes.enable { payload["enable"] = enable }
                _ = try await request(
                    "POST", base: base, path: "/panel/api/clients/update/" + pathComponent(email),
                    settings: settings, session: session, csrf: csrf, json: payload
                )
            } else if let enable = changes.enable {
                let raw = try await request(
                    "POST", base: base,
                    path: enable ? "/panel/api/clients/bulkEnable" : "/panel/api/clients/bulkDisable",
                    settings: settings, session: session, csrf: csrf, json: ["emails": [email]]
                )
                for item in JSONValue.array(JSONValue.object(raw)["skipped"]) {
                    let entry = JSONValue.object(item)
                    if JSONValue.string(entry["email"]) == email {
                        let reason = JSONValue.string(entry["reason"])
                        throw XUIError.rejected(reason.isEmpty ? "面板跳过了这个客户端" : reason)
                    }
                }
            }
        }
    }

    static func resetTraffic(_ settings: AppSettings, client: Client) async throws {
        guard let email = client.email, !email.isEmpty else { throw XUIError.missingClientData }
        try await withConnection(settings) { base, session, csrf in
            _ = try await request(
                "POST", base: base, path: "/panel/api/clients/resetTraffic/" + pathComponent(email),
                settings: settings, session: session, csrf: csrf
            )
        }
    }

    static func subscriptionBases(_ settings: AppSettings) async throws -> SubscriptionBases {
        try await withConnection(settings) { base, session, csrf in
            let raw = try await request(
                "POST", base: base, path: "/panel/api/setting/defaultSettings",
                settings: settings, session: session, csrf: csrf
            )
            let object = JSONValue.object(raw)
            func uri(_ enableKey: String, _ uriKey: String) -> String? {
                guard JSONValue.bool(object[enableKey]) else { return nil }
                let value = JSONValue.string(object[uriKey]).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            return SubscriptionBases(
                standard: uri("subEnable", "subURI"),
                clash: uri("subClashEnable", "subClashURI")
            )
        }
    }

    static func clientPayload(fromRecord record: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        let copied = [
            "email", "subId", "password", "auth", "flow", "security", "limitIp", "totalGB",
            "expiryTime", "enable", "tgId", "group", "comment", "reset", "resetDay",
            "resetWeekday", "resetMax", "trafficReset", "trafficResetDay",
            "privateKey", "publicKey", "preSharedKey", "forwardedPorts", "secret", "adTag",
            "limitHwid",
        ]
        for key in copied {
            if let value = record[key], !(value is NSNull) { out[key] = value }
        }
        out["id"] = JSONValue.string(record["uuid"])
        let allowed = JSONValue.string(record["allowedIPs"])
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if !allowed.isEmpty { out["allowedIPs"] = allowed }
        let keepAlive = JSONValue.int(record["keepAlive"])
        if keepAlive > 0 { out["keepAlive"] = keepAlive }
        let reverse = JSONValue.string(record["reverse"])
        if !reverse.isEmpty, let data = reverse.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            out["reverse"] = object
        }
        return out
    }

    private static func pathComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? value
    }

    // MARK: - Session

    static func normalizedBaseURLString(from rawURLString: String) throws -> String {
        let baseURL = try SecureURLPolicy.baseURL(from: rawURLString)
        var base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.hasSuffix("/panel/inbounds") {
            base = String(base.dropLast(15)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else if base.hasSuffix("/panel/settings") {
            base = String(base.dropLast(15)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else if base.hasSuffix("/panel") {
            base = String(base.dropLast(6)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return base
    }

    // Readers can have multiple requests in flight. Retiring a cache entry
    // must let its last user finish the whole operation, including a follow-up POST.
    private final class SessionOwner: Sendable {
        let session = XUIClient.makeSession()
        deinit { session.finishTasksAndInvalidate() }
    }

    private actor SessionCache {
        struct Entry {
            let base: String
            let username: String
            let password: String
            let owner: SessionOwner
            var session: URLSession { owner.session }
            let csrf: String?
            var onlineRoute: (method: String, path: String)?
        }

        private var entry: Entry?

        func cached(base: String, settings: AppSettings) -> Entry? {
            guard let entry, entry.base == base,
                  entry.username == settings.xuiUsername,
                  entry.password == settings.xuiPassword else { return nil }
            return entry
        }

        func clear() {
            entry = nil
        }

        func store(_ newEntry: Entry) {
            entry = newEntry
        }

        func rememberOnlineRoute(session: URLSession, method: String, path: String) {
            guard entry?.session === session else { return }
            entry?.onlineRoute = (method, path)
        }

        func invalidate(session: URLSession) {
            guard entry?.session === session else { return }
            entry = nil
        }
    }

    private static let sessionCache = SessionCache()

    private static func withConnection<T>(
        _ settings: AppSettings,
        useCache: Bool = true,
        _ body: (String, URLSession, String?) async throws -> T
    ) async throws -> T {
        let base: String
        do {
            base = try normalizedBaseURLString(from: settings.xuiBaseUrl)
        } catch {
            _ = ConnectionDiagnostics.record(
                service: "3X-UI",
                stage: "3X-UI 地址校验",
                route: "/",
                httpCode: nil,
                error: error
            )
            throw error
        }
        if !settings.xuiApiToken.isEmpty {
            let session = makeSession()
            defer { session.invalidateAndCancel() }
            return try await body(base, session, nil)
        }
        if useCache, settings.xuiTwoFactor.isEmpty,
           let cached = await sessionCache.cached(base: base, settings: settings) {
            defer { withExtendedLifetime(cached.owner) {} }
            do {
                return try await body(base, cached.session, cached.csrf)
            } catch {
                guard isAuthFailure(error) else { throw error }
                // Retry only an explicitly rejected cached session, once.
                // A timeout or a business error must never replay a write.
                await sessionCache.invalidate(session: cached.session)
                try Task.checkCancellation()
            }
        }
        let owner = SessionOwner()
        defer { withExtendedLifetime(owner) {} }
        let session = owner.session
        var csrf = try await login(base: base, settings: settings, session: session)
        if let fresh = await freshCSRFToken(base: base, settings: settings, session: session, fallback: csrf) {
            csrf = fresh
        }
        try Task.checkCancellation()
        if !useCache { return try await body(base, session, csrf) }
        await sessionCache.store(SessionCache.Entry(
            base: base,
            username: settings.xuiUsername,
            password: settings.xuiPassword,
            owner: owner,
            csrf: csrf,
            onlineRoute: nil
        ))
        do {
            return try await body(base, session, csrf)
        } catch {
            if isAuthFailure(error) {
                await sessionCache.invalidate(session: session)
            }
            throw error
        }
    }

    private static func isAuthFailure(_ error: Error) -> Bool {
        switch error as? XUIError {
        case .authentication, .http(401), .http(403): return true
        default: return false
        }
    }

    private static func freshCSRFToken(
        base: String,
        settings: AppSettings,
        session: URLSession,
        fallback: String?
    ) async -> String? {
        for path in ["/panel/csrf-token", "/csrf-token"] {
            if let raw = try? await request("GET", base: base, path: path, settings: settings, session: session, csrf: fallback, recordFailure: false),
               let token = raw as? String, !token.isEmpty {
                return token
            }
        }
        return fallback
    }

    private static func overview(base: String, settings: AppSettings, session: URLSession, csrf: String?) async throws -> XUIOverview {
        async let onlineTask = onlineEmails(base: base, settings: settings, session: session, csrf: csrf)
        let inbounds = try await inboundsList(base: base, settings: settings, session: session, csrf: csrf)
        let online = await onlineTask
        var clients = parseClients(inbounds: inbounds, online: online ?? [])
        var onlineUnknown = false
        if online == nil {
            onlineUnknown = true
            let now = Date().timeIntervalSince1970 * 1000
            for index in clients.indices {
                guard clients[index].online != true,
                      let timestamp = UnixTimestamp.panelMilliseconds(clients[index].lastOnline) else { continue }
                let last = Double(timestamp)
                if last <= now, now - last < onlineGraceMillis {
                    clients[index].online = true
                }
            }
        }
        clients.sort { ($0.used ?? 0) > ($1.used ?? 0) }
        return XUIOverview(
            configured: true,
            error: nil,
            clients: clients,
            onlineCount: clients.filter { $0.online == true }.count,
            clientCount: clients.count,
            onlineUnknown: onlineUnknown
        )
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config, delegate: ServiceRedirectPolicy.shared, delegateQueue: nil)
    }

    private static func headers(_ settings: AppSettings, base: String) -> [String: String] {
        var headers = [
            "Accept": "application/json",
            "X-Requested-With": "XMLHttpRequest"
        ]
        if var origin = URLComponents(string: base) {
            origin.path = ""; origin.query = nil; origin.fragment = nil
            headers["Origin"] = origin.string
            headers["Referer"] = base + "/"
        }
        if !settings.xuiApiToken.isEmpty {
            headers["Authorization"] = "Bearer \(settings.xuiApiToken)"
        }
        return headers
    }

    private static func login(base: String, settings: AppSettings, session: URLSession) async throws -> String? {
        guard let root = URL(string: base + "/"),
              let tokenURL = URL(string: base + "/csrf-token") else { throw XUIError.invalidURL }
        let page: Data
        let pageResponse: URLResponse
        do {
            (page, pageResponse) = try await session.data(from: root)
        } catch {
            _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 面板首页握手", route: "/", httpCode: nil, error: error)
            throw error
        }
        try checkHTTP(pageResponse, stage: "3X-UI 面板首页握手", route: "/")
        var token = csrfToken(in: String(data: page, encoding: .utf8) ?? "")
        if token == nil {
            let (data, response) = try await session.data(from: tokenURL)
            let status = (response as? HTTPURLResponse)?.statusCode
            if status != 404 && status != 405 {
                try checkHTTP(response, stage: "3X-UI CSRF 令牌获取", route: "/csrf-token")
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let value = obj["obj"] as? String, !value.isEmpty else {
                    _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI CSRF 令牌解析",
                        route: "/csrf-token", httpCode: status, error: XUIError.invalidResponse)
                    throw XUIError.invalidResponse
                }
                token = value
            }
        }
        let payload = ["username": settings.xuiUsername, "password": settings.xuiPassword,
                       "twoFactorCode": settings.xuiTwoFactor]
        for path in ["/login", "/panel/login"] {
            guard let url = URL(string: base + path) else { throw XUIError.invalidURL }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.setValue(token, forHTTPHeaderField: "X-CSRF-Token")
            for (k, v) in headers(settings, base: base) { request.setValue(v, forHTTPHeaderField: k) }
            request.httpBody = FormEncoding.body(payload)
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 登录请求", route: path, httpCode: nil, error: error)
                throw error
            }
            if let http = response as? HTTPURLResponse, [404, 405].contains(http.statusCode) { continue }
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 200
            try checkHTTP(response, stage: "3X-UI 登录请求", route: path)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["success"] != nil else {
                _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 登录响应解析", route: path, httpCode: httpCode, error: XUIError.invalidResponse)
                throw XUIError.invalidResponse
            }
            let message = JSONValue.string(obj["msg"])
            guard JSONValue.bool(obj["success"]) else {
                let authErr = XUIError.authentication(message.isEmpty ? nil : message)
                _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 账号认证", route: path, httpCode: httpCode, error: authErr)
                throw authErr
            }
            return token
        }
        _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 登录路由探测", route: "/panel/login", httpCode: 404, error: XUIError.http(404))
        throw XUIError.http(404)
    }

    static func csrfToken(in html: String) -> String? {
        let tags = html.matches(of: /<meta\b[^>]*>/)
        for tag in tags {
            let text = String(tag.output)
            guard text.range(of: #"name\s*=\s*["']csrf-token["']"#, options: .regularExpression) != nil,
                  let range = text.range(of: #"content\s*=\s*["'][^"']+["']"#, options: .regularExpression) else { continue }
            let attribute = String(text[range])
            guard let quote = attribute.firstIndex(where: { $0 == "\"" || $0 == "'" }) else { continue }
            return String(attribute[attribute.index(after: quote)..<attribute.index(before: attribute.endIndex)])
        }
        return nil
    }

    private static func checkHTTP(_ response: URLResponse, stage: String, route: String, recordFailure: Bool = true) throws {
        guard let http = response as? HTTPURLResponse else {
            if recordFailure {
                _ = ConnectionDiagnostics.record(service: "3X-UI", stage: stage, route: route, httpCode: nil, error: XUIError.invalidResponse)
            }
            throw XUIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let err = XUIError.http(http.statusCode)
            if recordFailure {
                _ = ConnectionDiagnostics.record(service: "3X-UI", stage: stage, route: route, httpCode: http.statusCode, error: err)
            }
            throw err
        }
    }

    private static func request(
        _ method: String,
        base: String,
        path: String,
        settings: AppSettings,
        session: URLSession,
        csrf: String?,
        json: Any? = nil,
        recordFailure: Bool = true
    ) async throws -> Any {
        guard let url = URL(string: base + path) else { throw XUIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
        for (k, v) in headers(settings, base: base) { request.setValue(v, forHTTPHeaderField: k) }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if recordFailure {
                _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 接口请求", route: path, httpCode: nil, error: error)
            }
            throw error
        }
        let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 200
        try checkHTTP(response, stage: "3X-UI 接口响应", route: path, recordFailure: recordFailure)
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            if recordFailure {
                _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 数据解析", route: path, httpCode: httpCode, error: XUIError.invalidResponse)
            }
            throw XUIError.invalidResponse
        }
        if let dict = obj as? [String: Any] {
            if dict["success"] as? Bool == false {
                let message = JSONValue.string(dict["msg"])
                let err = message.isEmpty ? XUIError.invalidResponse : XUIError.rejected(message)
                if recordFailure {
                    _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 业务响应", route: path, httpCode: httpCode, error: err)
                }
                throw err
            }
            return dict["obj"] ?? dict
        }
        return obj
    }

    private static func inboundsList(base: String, settings: AppSettings, session: URLSession, csrf: String?) async throws -> [[String: Any]] {
        let raw: Any
        do {
            raw = try await request("GET", base: base, path: "/panel/api/inbounds/list", settings: settings, session: session, csrf: csrf)
        } catch XUIError.http(let code) where [404, 405].contains(code) {
            raw = try await request("POST", base: base, path: "/panel/api/inbounds/list", settings: settings, session: session, csrf: csrf)
        }
        if let arr = raw as? [[String: Any]] { return arr }
        if let arr = raw as? [Any] { return arr.compactMap { $0 as? [String: Any] } }
        if let dict = raw as? [String: Any] {
            let list = dict["list"] ?? dict["obj"]
            if let arr = list as? [[String: Any]] { return arr }
            if let arr = list as? [Any] { return arr.compactMap { $0 as? [String: Any] } }
        }
        _ = ConnectionDiagnostics.record(service: "3X-UI", stage: "3X-UI 节点列表解析", route: "/panel/api/inbounds/list", httpCode: 200, error: XUIError.invalidResponse)
        throw XUIError.invalidResponse
    }

    private static func onlineEmails(
        base: String, settings: AppSettings, session: URLSession, csrf: String?
    ) async -> Set<String>? {
        let paths = [
            ("POST", "/panel/api/clients/onlines"),
            ("POST", "/panel/api/inbounds/onlines"),
            ("GET", "/panel/api/inbounds/onlines"),
            ("GET", "/panel/api/clients/onlines"),
        ]
        func emails(in raw: Any) -> Set<String>? {
            guard raw is [Any] else { return nil }
            var found = Set<String>()
            for item in JSONValue.array(raw) {
                if let s = item as? String, !s.isEmpty { found.insert(s) }
                if let d = item as? [String: Any] {
                    let email = JSONValue.string(d["email"])
                    if !email.isEmpty { found.insert(email) }
                }
            }
            return found
        }
        if let known = await sessionCache.cached(base: base, settings: settings)?.onlineRoute,
           let raw = try? await request(known.method, base: base, path: known.path, settings: settings, session: session, csrf: csrf, recordFailure: false),
           let found = emails(in: raw) {
            return found
        }
        var determined: (method: String, path: String, emails: Set<String>)?
        for (method, path) in paths {
            guard let raw = try? await request(method, base: base, path: path, settings: settings, session: session, csrf: csrf, recordFailure: false),
                  let found = emails(in: raw) else { continue }
            if determined == nil { determined = (method, path, found) }
            if !found.isEmpty {
                determined = (method, path, found)
                break
            }
        }
        guard let determined else { return nil }
        await sessionCache.rememberOnlineRoute(session: session, method: determined.method, path: determined.path)
        return determined.emails
    }

    private static let onlineGraceMillis: Double = 5 * 60 * 1000

    private static func parseClients(inbounds: [[String: Any]], online: Set<String>) -> [Client] {
        var clients: [Client] = []
        for inbound in inbounds {
            let settingsObj = JSONValue.object(inbound["settings"])
            var meta: [String: [String: Any]] = [:]
            for item in JSONValue.array(settingsObj["clients"]) {
                guard let dict = item as? [String: Any] else { continue }
                let email = JSONValue.string(dict["email"])
                if !email.isEmpty { meta[email] = dict }
            }
            let remark = JSONValue.string(inbound["remark"])
            let proto = JSONValue.string(inbound["protocol"])
            let stats = inbound["clientStats"] ?? inbound["client_stats"]
            for item in JSONValue.array(stats) {
                guard let stat = item as? [String: Any] else { continue }
                let email = JSONValue.string(stat["email"])
                let info = meta[email] ?? [:]
                let up = JSONValue.int(stat["up"])
                let down = JSONValue.int(stat["down"])
                var total = JSONValue.int(stat["total"])
                if total == 0 { total = JSONValue.int(info["totalGB"]) }
                let used = TrafficBytes.add(up, down)
                let expiry = JSONValue.int(stat["expiryTime"] ?? info["expiryTime"])
                clients.append(
                    Client(
                        email: email,
                        comment: JSONValue.string(info["comment"]).isEmpty ? email : JSONValue.string(info["comment"]),
                        inbound: remark,
                        protocol: proto,
                        used: used,
                        up: up,
                        down: down,
                        total: total,
                        percent: total > 0 ? Double(used) * 100 / Double(total) : nil,
                        expiryTime: expiry > 0 ? UnixTimestamp.panelMilliseconds(expiry) : expiry,
                        lastOnline: JSONValue.int(stat["lastOnline"]),
                        online: online.contains(email),
                        enable: JSONValue.bool(stat["enable"] ?? info["enable"], default: true),
                        subId: JSONValue.string(info["subId"]).isEmpty ? nil : JSONValue.string(info["subId"])
                    )
                )
            }
        }
        return clients
    }
}
