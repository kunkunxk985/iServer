import Foundation

@main
struct ClientColumnRegression {
    static func main() {
        // Allow room in the narrowest detail column for AppKit cell insets,
        // dividers and the always-visible scroller accessibility setting.
        let columns = ClientColumnShare.columns
        guard columns.count == 6, columns.allSatisfy({
            $0.minimum > 0 && $0.minimum <= $0.ideal && $0.ideal <= ($0.maximum ?? .infinity)
        }), columns.reduce(0, { $0 + $1.minimum }) + 132 <= 660 else {
            fail("Native column limits must fit a 660pt detail view")
        }
        guard ClientColumnShare.copy.maximum == ClientColumnShare.copy.minimum,
              ClientColumnShare.lastOnline.minimum >= 90, ClientColumnShare.usage.minimum >= 76,
              ClientColumnShare.name.maximum == nil else {
            fail("The name can grow freely, copy is fixed, timestamps and values remain readable")
        }

        guard ClientFilter.online.title(onlineUnknown: true) == "最近活跃",
              ClientFilter.online.title(onlineUnknown: false) == "在线" else {
            fail("Estimated presence must have its own filter label")
        }

        let mac = Client(email: "desk@example.test", comment: "Mac 10", inbound: "Tokyo",
                         used: 90, total: 100, percent: 90, lastOnline: 10, online: true, enable: true)
        let pad = Client(email: "tablet@example.test", comment: "Pad", inbound: "Tokyo",
                         used: 4, total: 0, percent: 0, lastOnline: 24, online: false, enable: true)
        let phone = Client(email: "mobile@example.test", comment: "Phone", inbound: "London",
                           used: 44, total: 50, percent: 88, lastOnline: 30, online: false, enable: false)
        let mini = Client(email: "mini@example.test", comment: "Mac 2", inbound: "London",
                          used: 90, total: 100, percent: 90, lastOnline: 50, online: false, enable: true)
        let all = [mac, pad, phone, mini]
        func names(_ column: ClientSort.Column, ascending: Bool? = nil,
                   filter: ClientFilter = .all, query: String = "") -> [String] {
            let list = ClientList(filter: filter, query: query, sort: ClientSort(column, ascending: ascending))
            return list.visible(in: all).map(\.name)
        }
        guard names(.usage) == ["Mac 2", "Mac 10", "Phone", "Pad"],
              names(.name) == ["Mac 2", "Mac 10", "Pad", "Phone"],
              names(.name, ascending: false) == ["Phone", "Pad", "Mac 10", "Mac 2"],
              names(.recent) == ["Mac 10", "Mac 2", "Phone", "Pad"],
              names(.quota, ascending: true) == ["Phone", "Mac 2", "Mac 10", "Pad"] else {
            fail("Column sorts preserve numeric names, online priority, unlimited quotas and stable ties")
        }
        guard names(.usage, filter: .online) == ["Mac 10"],
              names(.usage, filter: .warn) == ["Mac 2", "Mac 10"],
              names(.recent, filter: .warn) == ["Mac 10", "Mac 2"],
              names(.name, filter: .off) == ["Phone"],
              names(.name, filter: .warn, query: "  toKYo ") == ["Mac 10"],
              names(.name, query: "TABLet@") == ["Pad"],
              names(.usage, query: "missing").isEmpty else {
            fail("The visible order for table and sheet must include only matching rows")
        }
        guard ClientList.totalUsage(all) == 228,
              ClientList.totalUsage([Client(used: .max), phone]) == Int.max else {
            fail("The visible total must saturate on overflow")
        }
        print("PASS native table widths, sorting, search, overlapping filters and totals")
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL \(message)")
        exit(1)
    }
}
