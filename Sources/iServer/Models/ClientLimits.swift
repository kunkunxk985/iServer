import Foundation

/// A delayed expiry has no absolute date. The date picker shows a suggested
/// value until the user chooses a date or a preset.
struct ClientLimits: Equatable {
    private static let gib = 1_073_741_824.0
    var quotaGB: Double = 0
    var unlimited = true
    var expiry = Date()
    var neverExpires = true
    private var hasExplicitExpiry = false

    init() {}

    init(_ client: Client, now: Date = Date(), calendar: Calendar = .current) {
        let total = client.total ?? 0
        unlimited = total <= 0
        quotaGB = total > 0 ? (Double(total) / Self.gib * 100).rounded() / 100 : 100
        if let date = client.expiryDate {
            expiry = date
            neverExpires = false
        } else {
            expiry = calendar.date(byAdding: .day, value: 30, to: now) ?? now
            neverExpires = client.delayedStartDays == nil
        }
    }

    var quotaBytes: Int? {
        if unlimited { return 0 }
        guard quotaGB.isFinite, quotaGB > 0, quotaGB <= 1_000_000,
              let value = Int(exactly: (quotaGB * Self.gib).rounded()), value > 0 else { return nil }
        return value
    }

    mutating func extend(days: Int, from client: Client, now: Date = Date(), calendar: Calendar = .current) {
        let anchor = max(client.expiryDate ?? now, now)
        guard let date = calendar.date(byAdding: .day, value: days, to: anchor) else { return }
        neverExpires = false
        expiry = date
        hasExplicitExpiry = client.delayedStartDays != nil
    }

    /// Reject the whole edit if either changed value cannot be sent safely.
    func changes(from original: Self, calendar: Calendar = .current) -> ClientChanges? {
        var changes = ClientChanges()
        if unlimited != original.unlimited || (!unlimited && quotaGB != original.quotaGB) {
            guard let quotaBytes else { return nil }
            changes.totalBytes = quotaBytes
        }
        let sameDay = calendar.isDate(expiry, inSameDayAs: original.expiry)
        if neverExpires != original.neverExpires || (!neverExpires && (!sameDay || hasExplicitExpiry)) {
            if neverExpires {
                changes.expiryTime = 0
            } else {
                guard let interval = calendar.dateInterval(of: .day, for: expiry),
                      let milliseconds = Int(exactly: ((interval.end.timeIntervalSince1970 - 1) * 1000).rounded()),
                      milliseconds > 0 else { return nil }
                changes.expiryTime = milliseconds
            }
        }
        return changes
    }
}
