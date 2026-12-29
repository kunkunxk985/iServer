import Foundation

enum BWHError: LocalizedError {
    case api(String)
    case http(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .api(let message):
            return message.isEmpty
                ? "KiwiVM API 拒绝认证（VEID 或 API Key 无效）。"
                : "KiwiVM API 拒绝请求：\(message)"
        case .http(401), .http(403):
            return "KiwiVM API 拒绝访问（HTTP 权限校验未通过），请重新验证凭证。"
        case .http(let code):
            return "KiwiVM API 请求失败（HTTP \(code)），请稍后重试。"
        case .invalidResponse:
            return "KiwiVM API 返回了无法识别的数据格式。"
        }
    }

    static func needsSettings(_ error: Error) -> Bool {
        guard let error = error as? BWHError else { return false }
        switch error {
        case .api, .http(401), .http(403): return true
        default: return false
        }
    }

    static func safeMessage(_ error: Error) -> String {
        if let error = error as? BWHError { return error.localizedDescription }
        if let error = error as? TransportSecurityError { return error.localizedDescription }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut:
                return "KiwiVM API 请求超时（-1001），请检查网络或本地代理节点。"
            case NSURLErrorNotConnectedToInternet:
                return "当前网络已断开（-1009），恢复联网后将自动重连。"
            case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
                return "KiwiVM API 网络连接中断（\(nsError.code)），请检查网络与代理状态。"
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return "无法解析 KiwiVM 接口域名（\(nsError.code)），请检查 DNS 或本地代理。"
            default:
                break
            }
        }
        return "KiwiVM API 请求失败（\(nsError.code)），请检查连接与设置。"
    }
}

enum BWHClient {
    /// A single service-info request is sufficient for connection setup.
    /// Live metrics and usage history belong to the subsequent overview refresh.
    static func verifyConnection(_ settings: AppSettings) async throws {
        let raw = try await callData("getServiceInfo", settings: settings, timeout: 20, recordFailure: true)
        _ = try serviceInfo(raw)
        ConnectionDiagnostics.clear(for: "Bandwagon")
    }

    private static func serviceInfo(_ data: Data) throws -> [String: Any] {
        let info = try decode(data, route: "/v1/getServiceInfo")
        guard !JSONValue.string(info["hostname"]).isEmpty || !JSONValue.string(info["plan"]).isEmpty
                || info["plan_monthly_data"] is NSNumber else {
            _ = ConnectionDiagnostics.record(
                service: "Bandwagon", stage: "确认主机信息", route: "/v1/getServiceInfo",
                error: BWHError.invalidResponse
            )
            throw BWHError.invalidResponse
        }
        return info
    }

    static func fetch(_ settings: AppSettings) async throws -> (BWHOverview, [HistoryPoint]?) {
        // All three calls start together. `ve_used_disk_space_b` and
        // `ve_status` are NOT part of getServiceInfo — KiwiVM only reports
        // them from getLiveServiceInfo, and only on KVM — and KiwiVM
        // documents the live call as taking up to 15 seconds, so nothing
        // here may wait in series. getServiceInfo is awaited first: if it
        // throws, leaving the scope cancels the optional calls instead of
        // letting a failure wait on them.
        async let infoRaw = callData("getServiceInfo", settings: settings, timeout: 20, recordFailure: true)
        async let liveRaw = optionalData("getLiveServiceInfo", settings: settings, timeout: 45)
        async let statsRaw = optionalData("getRawUsageStats", settings: settings, timeout: 40)
        let info = try serviceInfo(try await infoRaw)
        ConnectionDiagnostics.clear(for: "Bandwagon")
        let (liveBytes, statsBytes) = await (liveRaw, statsRaw)
        let live = liveBytes.flatMap { try? decode($0, route: nil) } ?? [:]
        let stats = statsBytes.flatMap { try? decode($0, route: nil) }

        let multiplier = max(JSONValue.double(info["monthly_data_multiplier"]), 1)
        func scaledBytes(_ value: Any?) throws -> Int {
            let bytes = max(0, JSONValue.int(value))
            if multiplier == 1 { return bytes }
            guard let scaled = Int(exactly: (Double(bytes) * multiplier).rounded(.towardZero)) else {
                throw BWHError.invalidResponse
            }
            return scaled
        }
        let used = try scaledBytes(info["data_counter"])
        let quota = try scaledBytes(info["plan_monthly_data"])
        let ips = JSONValue.array(info["ip_addresses"]).map(JSONValue.string)
        let overview = BWHOverview(
            configured: true,
            error: nil,
            hostname: JSONValue.string(info["hostname"]),
            ip: ips.first,
            location: JSONValue.string(info["node_location"]).isEmpty ? JSONValue.string(info["node_location_id"]) : JSONValue.string(info["node_location"]),
            node: JSONValue.string(info["node_alias"]),
            plan: JSONValue.string(info["plan"]),
            os: JSONValue.string(info["os"]),
            vmType: JSONValue.string(info["vm_type"]),
            status: {
                let liveStatus = JSONValue.string(live["ve_status"])
                if !liveStatus.isEmpty { return liveStatus }
                let ve = JSONValue.string(info["ve_status"])
                if !ve.isEmpty { return ve }
                let plain = JSONValue.string(info["status"])
                if !plain.isEmpty { return plain }
                return nil
            }(),
            usedBytes: used,
            quotaBytes: quota,
            usedPercent: quota > 0 ? (Double(used) * 100 / Double(quota)) : 0,
            resetAt: JSONValue.int(info["data_next_reset"]),
            ramBytes: JSONValue.int(info["plan_ram"]),
            ramUsedBytes: ramUsed(info, live: live),
            diskBytes: JSONValue.int(info["plan_disk"]),
            diskUsedBytes: diskUsed(live)
        )

        return (overview, stats.flatMap(history))
    }

    /// nil means unavailable. Only an explicit empty collection clears the chart.
    private static func history(_ stats: [String: Any]) -> [HistoryPoint]? {
        let collections = [stats["data"], stats["array"]].compactMap { raw -> [Any]? in
            guard raw is [Any] || raw is [String: Any] else { return nil }
            return JSONValue.array(raw)
        }
        guard let rows = collections.first(where: { !$0.isEmpty }) else {
            return collections.isEmpty ? nil : []
        }
        let history = rows.compactMap(parseRow).sorted { ($0.t ?? 0) < ($1.t ?? 0) }
        return history.isEmpty ? nil : merged(history, limit: 2_000)
    }

    private static func diskUsed(_ live: [String: Any]) -> Int? {
        let bytes = JSONValue.int(live["ve_used_disk_space_b"])
        return bytes > 0 ? bytes : nil
    }

    private static func ramUsed(_ info: [String: Any], live: [String: Any]) -> Int? {
        let total = JSONValue.int(info["plan_ram"])
        let availableKB = JSONValue.int(live["mem_available_kb"])
        let (availableBytes, overflow) = availableKB.multipliedReportingOverflow(by: 1024)
        guard total > 0, availableKB > 0, !overflow else { return nil }
        let used = total - availableBytes
        return used > 0 ? min(used, total) : nil
    }

    private static func optionalData(_ command: String, settings: AppSettings, timeout: TimeInterval) async -> Data? {
        try? await callData(command, settings: settings, timeout: timeout, recordFailure: false)
    }

    private static func callData(
        _ command: String,
        settings: AppSettings,
        timeout: TimeInterval,
        recordFailure: Bool
    ) async throws -> Data {
        let route = "/v1/\(command)"
        let baseURL: URL
        do {
            baseURL = try SecureURLPolicy.baseURL(from: settings.bwhApiBase)
        } catch {
            if recordFailure {
                _ = ConnectionDiagnostics.record(
                    service: "Bandwagon",
                    stage: "KiwiVM 地址校验",
                    route: route,
                    httpCode: nil,
                    error: error
                )
            }
            throw error
        }
        let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/\(command)") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormEncoding.body(["veid": settings.bwhVeid, "api_key": settings.bwhApiKey])
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request, delegate: ServiceRedirectPolicy.shared)
        } catch {
            if recordFailure {
                _ = ConnectionDiagnostics.record(
                    service: "Bandwagon",
                    stage: "KiwiVM 接口请求",
                    route: route,
                    httpCode: nil,
                    error: error
                )
            }
            throw error
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if recordFailure {
                _ = ConnectionDiagnostics.record(
                    service: "Bandwagon",
                    stage: "KiwiVM HTTP 响应",
                    route: route,
                    httpCode: code,
                    error: BWHError.http(code)
                )
            }
            throw BWHError.http(code)
        }
        return data
    }

    private static func decode(_ data: Data, route: String?) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = Int(JSONValue.string(obj["error"])) else {
            if let route {
                _ = ConnectionDiagnostics.record(
                    service: "Bandwagon",
                    stage: "KiwiVM 数据解析",
                    route: route,
                    httpCode: 200,
                    error: BWHError.invalidResponse
                )
            }
            throw BWHError.invalidResponse
        }
        if code != 0 {
            // A provider error message can echo the POST body.
            let err = BWHError.api("")
            if let route {
                _ = ConnectionDiagnostics.record(
                    service: "Bandwagon",
                    stage: "KiwiVM 凭证校验",
                    route: route,
                    httpCode: 200,
                    error: err
                )
            }
            throw err
        }
        return obj
    }

    static func merged(_ points: [HistoryPoint], limit: Int) -> [HistoryPoint] {
        guard limit > 1, points.count > limit else { return points }
        let groupSize = (points.count + limit - 1) / limit
        var folded: [HistoryPoint] = []
        folded.reserveCapacity((points.count / groupSize) + 1)
        var index = 0
        while index < points.count {
            let end = min(index + groupSize, points.count)
            var inbound = 0
            var outbound = 0
            var cpuTotal = 0.0
            for offset in index..<end {
                inbound = TrafficBytes.add(inbound, points[offset].inbound ?? 0)
                outbound = TrafficBytes.add(outbound, points[offset].out ?? 0)
                cpuTotal += points[offset].cpu ?? 0
            }
            folded.append(HistoryPoint(
                t: points[end - 1].t,
                inbound: inbound,
                out: outbound,
                cpu: cpuTotal / Double(end - index)
            ))
            index = end
        }
        return folded
    }

    private static func parseRow(_ row: Any) -> HistoryPoint? {
        func point(_ time: Int, _ cpu: Any?, _ inbound: Any?, _ outbound: Any?) -> HistoryPoint? {
            guard let timestamp = UnixTimestamp.seconds(time), inbound != nil || outbound != nil,
                  let received = JSONValue.parsedInt(inbound ?? 0), received >= 0,
                  let sent = JSONValue.parsedInt(outbound ?? 0), sent >= 0 else { return nil }
            return HistoryPoint(t: timestamp, inbound: received, out: sent, cpu: JSONValue.double(cpu))
        }
        if let dict = row as? [String: Any] {
            var ts = JSONValue.int(dict["timestamp"])
            if ts == 0 { ts = JSONValue.int(dict["time"]) }
            if ts == 0 { ts = JSONValue.int(dict["t"]) }
            return point(ts, dict["cpu"] ?? dict["cpu_usage"],
                         dict["network_in_bytes"] ?? dict["net_in"] ?? dict["network_in"],
                         dict["network_out_bytes"] ?? dict["net_out"] ?? dict["network_out"])
        }
        if let arr = row as? [Any], arr.count >= 3 {
            return point(JSONValue.int(arr[0]), arr[1], arr.count >= 4 ? arr[arr.count - 2] : nil, arr.last)
        }
        return nil
    }
}
