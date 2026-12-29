#if canImport(IServerRegressionCore)
@testable import IServerRegressionCore
#endif
import Foundation

@main
struct ClientColumnRegression {
    static func main() {
        checkLayout()
        // Allow room in the narrowest detail column for AppKit cell insets,
        // dividers and the always-visible scroller accessibility setting.
        let columns = ClientColumnShare.columns
        let narrow = DashboardLayout(size: CGSize(width: 660, height: 630))
        guard columns.count == 6, columns.allSatisfy({
            $0.minimum > 0 && $0.minimum <= $0.ideal && $0.ideal <= ($0.maximum ?? .infinity)
        }), columns.reduce(0, { $0 + $1.ideal }) + 132 <= narrow.clientTableWidth else {
            fail("Initial column widths must fit the table inside a 660pt detail view")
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
        let pad = Client(email: "tablet@example.test", comment: "Pad", inbound: "Tokyo", protocol: "VLESS",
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
              names(.name, query: "  vlEss\n") == ["Pad"],
              names(.name, filter: .online, query: "vless").isEmpty,
              !ClientList(filter: .all, query: " \n ", sort: ClientSort(.name)).isFiltered,
              names(.usage, query: "missing").isEmpty else {
            fail("The visible order for table and sheet must include only matching rows")
        }
        guard ClientList.totalUsage(all) == 228,
              ClientList.totalUsage([Client(used: .max), phone]) == Int.max else {
            fail("The visible total must saturate on overflow")
        }
        let over = Client(email: "over", used: 57, total: 50)
        let unknown = Client(email: "unknown", total: 100)
        guard over.quotaBalance == -7, over.quotaPercentText == "114%",
              mac.quotaBalance == 10, mac.quotaPercentText == "90%",
              pad.quotaBalance == nil, unknown.quotaPercentText == nil,
              Client(used: 100, total: 100).quotaBalance == 0,
              Client(used: 9999, total: 10000).quotaPercentText == "<100%",
              Client(used: .min, total: .max).quotaBalance == nil else {
            fail("Show remaining, overage and unknown usage without rounding a positive balance to 100%")
        }
        let limited = ClientList.highestQuotaUsage(all + [unknown, over])
        let seven = (1...7).map { (index: Int) in Client(email: "user\(index)", used: index, total: 10) }
        guard limited.map(\.id) == [over.id, mac.id, mini.id, phone.id],
              over.quotaFraction > 1, pad.quotaFraction == 0,
              ClientList.highestQuotaUsage([pad, unknown]).isEmpty,
              ClientList.highestQuotaUsage(seven).compactMap(\.used) == [7, 6, 5, 4, 3] else {
            fail("Quota rankings use the highest ratios, stable ties and only known, limited usage")
        }
        print("PASS adaptive dashboard, native table widths, sorting, search, filters and quota summaries")
    }

    private static func checkLayout() {
        let ordinary = DashboardLayout(size: CGSize(width: 954, height: 708))
        let full = DashboardLayout(size: CGSize(width: 2354, height: 1388))
        guard !ordinary.wide, ordinary.rankLimit == 8, full.wide,
              full.width > 1160, full.rankLimit >= 17, full.clientTableWidth <= 1350 else {
            fail("A full screen should use separate panels and a readable table")
        }
        for width in [660, 724, 954, 1279, 1280, 1500, 2354, 3900] {
            for height in [630, 708, 900, 1388, 2200] {
                let layout = DashboardLayout(size: CGSize(width: CGFloat(width), height: CGFloat(height)))
                let secondary = layout.wide ? layout.summaryWidth + layout.gap : 0
                guard layout.width + 2 * layout.margin <= layout.size.width,
                      abs(layout.clientTableWidth + secondary - layout.width) < 0.01,
                      layout.clientTableWidth >= 630, layout.clientTableWidth <= 1350,
                      (6...20).contains(layout.rankLimit) else {
                    fail("Unexpected dashboard geometry at \(width) by \(height)")
                }
                if layout.wide {
                    guard layout.summaryWidth >= 390,
                          layout.width - layout.gap - layout.rankingWidth >= 700 else {
                        fail("Wide panels must leave enough space for the forecast and chart")
                    }
                }
            }
        }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL \(message)")
        exit(1)
    }
}
