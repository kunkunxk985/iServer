import Foundation

extension Client {
    /// The list and quick switcher both accept identity, inbound and protocol.
    func matchesSearch(_ text: String) -> Bool {
        text.isEmpty || name.localizedCaseInsensitiveContains(text)
            || email?.localizedCaseInsensitiveContains(text) == true
            || inbound?.localizedCaseInsensitiveContains(text) == true
            || self.protocol?.localizedCaseInsensitiveContains(text) == true
    }

    var quotaFraction: Double {
        guard let total, total > 0, let used, used > 0 else { return 0 }
        return Double(used) / Double(total)
    }

    /// A negative balance is an overage. Unlimited and missing measurements
    /// have no balance, unlike an exactly exhausted quota.
    var quotaBalance: Int? {
        guard let total, total > 0, let used, used >= 0 else { return nil }
        return total - used
    }

    var quotaPercentText: String? {
        guard quotaBalance != nil else { return nil }
        return ByteFormat.percent(quotaFraction * 100)
    }
}

enum ClientFilter: String, CaseIterable {
    case all = "全部"
    case online = "在线"
    case warn = "预警"
    case off = "停用"

    /// When the live presence endpoint is unavailable, the panel reports
    /// recent activity derived from timestamps. Never label that as live.
    func title(onlineUnknown: Bool) -> String {
        self == .online && onlineUnknown ? "最近活跃" : rawValue
    }

    func includes(_ client: Client) -> Bool {
        switch self {
        case .all: true
        case .online: client.isConnected
        case .warn: client.isWarned
        case .off: client.isDeactivated
        }
    }
}

struct ClientSort: SortComparator {
    enum Column: String {
        case usage = "用量"
        case name = "客户端"
        case recent = "上次在线"
        case quota = "配额"
    }

    var column: Column
    var order: SortOrder

    init(_ column: Column, ascending: Bool? = nil) {
        self.column = column
        order = (ascending ?? (column == .name)) ? .forward : .reverse
    }

    func compare(_ lhs: Client, _ rhs: Client) -> ComparisonResult {
        func numeric(_ a: Int, _ b: Int) -> ComparisonResult {
            a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
        }

        func cap(_ client: Client) -> Int {
            let total = client.total ?? 0
            return total > 0 ? total : Int.max
        }

        func lastActivity(_ client: Client) -> Int {
            client.isConnected ? .max : (client.lastOnline ?? 0)
        }

        let result: ComparisonResult = switch column {
        case .name: lhs.name.localizedStandardCompare(rhs.name)
        case .recent: numeric(lastActivity(lhs), lastActivity(rhs))
        case .usage: numeric(lhs.used ?? 0, rhs.used ?? 0)
        case .quota: numeric(cap(lhs), cap(rhs))
        }
        if result == .orderedSame { return lhs.name.localizedStandardCompare(rhs.name) }
        if order == .forward { return result }
        return result == .orderedAscending ? .orderedDescending : .orderedAscending
    }
}

/// Table rows and previous/next in the detail sheet share the same ordering.
struct ClientList {
    var filter: ClientFilter
    var query: String
    var sort: ClientSort

    var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isFiltered: Bool { filter != .all || !searchText.isEmpty }

    func visible(in clients: [Client]) -> [Client] {
        let text = searchText
        return clients.filter { filter.includes($0) && $0.matchesSearch(text) }.sorted(using: sort)
    }

    static func totalUsage(_ clients: [Client]) -> Int {
        clients.reduce(0) { partial, client in
            let (result, overflow) = partial.addingReportingOverflow(max(0, client.used ?? 0))
            return overflow ? Int.max : result
        }
    }

    static func highestQuotaUsage(_ clients: [Client]) -> ArraySlice<Client> {
        clients.filter { $0.quotaBalance != nil }
            .sorted {
                if $0.quotaFraction == $1.quotaFraction { return $0.id < $1.id }
                return $0.quotaFraction > $1.quotaFraction
            }
            .prefix(5)
    }
}
