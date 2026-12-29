import Foundation

enum TrafficRange: String, CaseIterable, Identifiable {
    case day = "24 小时"
    case week = "7 天"
    case month = "30 天"
    case all = "全部"

    var id: String { rawValue }

    var seconds: Int? {
        switch self {
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        case .all: nil
        }
    }
}

struct TrafficSample: Identifiable, Equatable, Hashable {
    let timestamp: Int
    let inbound: Int
    let outbound: Int

    var id: Int { timestamp }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(timestamp)) }
    var peak: Int { max(inbound, outbound) }
}

struct DailyBucket: Identifiable, Equatable, Hashable {
    let day: Date
    var inbound: Int
    var outbound: Int
    var id: Date { day }
}

struct HourlyBucket: Identifiable, Equatable, Hashable {
    let hourStart: Date
    var inbound: Int
    var outbound: Int
    var id: Date { hourStart }
}

struct MonthlyBucket: Identifiable, Equatable, Hashable {
    let month: Date
    var inbound: Int
    var outbound: Int
    var id: Date { month }
}

struct TrafficBucketID: Hashable {
    let kind: Int
    let date: Date
}

enum TrafficBucket: Identifiable, Hashable {
    case hour(HourlyBucket)
    case day(DailyBucket)
    case month(MonthlyBucket)

    var id: TrafficBucketID {
        switch self {
        case .hour(let bucket): TrafficBucketID(kind: 0, date: bucket.hourStart)
        case .day(let bucket): TrafficBucketID(kind: 1, date: bucket.day)
        case .month(let bucket): TrafficBucketID(kind: 2, date: bucket.month)
        }
    }

    var date: Date {
        switch self {
        case .hour(let bucket): bucket.hourStart
        case .day(let bucket): bucket.day
        case .month(let bucket): bucket.month
        }
    }

    var inbound: Int {
        switch self {
        case .hour(let bucket): bucket.inbound
        case .day(let bucket): bucket.inbound
        case .month(let bucket): bucket.inbound
        }
    }

    var outbound: Int {
        switch self {
        case .hour(let bucket): bucket.outbound
        case .day(let bucket): bucket.outbound
        case .month(let bucket): bucket.outbound
        }
    }
}

/// Memoizes the raw-sample derivation, which is the expensive part of drawing a
/// traffic view: it builds a dictionary of every point and sorts it.
///
/// SwiftUI re-evaluates a computed property on *every read*, so a view that
/// touches its buckets nine times per body rebuilt that array nine times per
/// frame. Keyed on the point array, so a refresh that changes the data still
/// recomputes, and every read within one frame is free.
final class TrafficSampleCache {
    private var cachedPoints: [HistoryPoint]?
    private var cachedSamples: [TrafficSample] = []
    private var cachedBuckets: [TrafficRange: [TrafficBucket]] = [:]
    private var cachedAxes: [TrafficRange: [Date]] = [:]
    private var cachedSummaries: [TrafficRange: TrafficSummary] = [:]
    private var timeZone = TimeZone.current

    func samples(from points: [HistoryPoint]) -> [TrafficSample] {
        // Native Array equality already fast-paths shared storage.
        let zone = TimeZone.current
        if timeZone == zone, let cachedPoints, cachedPoints == points { return cachedSamples }
        timeZone = zone
        cachedSamples = TrafficChartData.samples(from: points)
        cachedPoints = points
        cachedBuckets = [:]
        cachedAxes = [:]
        cachedSummaries = [:]
        return cachedSamples
    }

    func visible(_ points: [HistoryPoint], range: TrafficRange) -> [TrafficSample] {
        TrafficChartData.visible(samples(from: points), range: range)
    }

    /// The exact buckets a view draws, so a summary row and the plotted series
    /// can never disagree, and so the range's totals stay trimmed to the same
    /// nominal bucket count the chart shows.
    func buckets(for points: [HistoryPoint], range: TrafficRange) -> [TrafficBucket] {
        // Re-key first. Reading the range cache before this would serve buckets
        // built from the previous point array, because only `samples(from:)`
        // knows whether the data changed.
        _ = samples(from: points)
        if let cached = cachedBuckets[range] { return cached }
        let inRange = TrafficChartData.visible(cachedSamples, range: range)
        let trimmed = TrafficChartData.trimmed(
            TrafficChartData.buckets(from: inRange, range: range),
            for: range
        )
        cachedBuckets[range] = trimmed
        return trimmed
    }

    func axisDates(for points: [HistoryPoint], range: TrafficRange) -> [Date] {
        _ = samples(from: points)
        if let ticks = cachedAxes[range] { return ticks }
        let visible = TrafficChartData.visible(cachedSamples, range: range)
        let ticks = TrafficChartData.axisDates(for: visible, range: range)
        cachedAxes[range] = ticks
        return ticks
    }

    func summary(for points: [HistoryPoint], range: TrafficRange) -> TrafficSummary {
        let values = buckets(for: points, range: range)
        if let summary = cachedSummaries[range] { return summary }
        let summary = TrafficChartData.summary(for: values)
        cachedSummaries[range] = summary
        return summary
    }
}

struct TrafficSummary: Equatable {
    let inboundTotal: Int
    let outboundTotal: Int
    /// Highest single-direction bucket. This is what the chart's y-axis has to
    /// cover, because the plotted series are one direction each.
    let peak: Int
    /// Highest combined (download + upload) bucket. The summary row reports this
    /// instead of `peak`, so the "busiest bucket" figure is on the same footing as
    /// the daily average — otherwise a single-direction peak can read as *lower*
    /// than the combined average, which looks like a bug.
    let combinedPeak: Int
}

enum TrafficChartData {
    /// The same seven days feed the forecast, summary and menu bar.
    static func recentDays(from points: [HistoryPoint], calendar: Calendar = .current) -> [DailyBucket] {
        let recent = visible(samples(from: points), range: .week)
        return trimmed(dailyBuckets(from: recent, calendar: calendar), for: .week)
    }

    static func todayTotal(from days: [DailyBucket], calendar: Calendar = .current) -> Int? {
        guard let last = days.last, calendar.isDateInToday(last.day) else { return nil }
        return TrafficBytes.add(last.inbound, last.outbound)
    }

    static func samples(from points: [HistoryPoint]) -> [TrafficSample] {
        var byTimestamp: [Int: TrafficSample] = [:]
        for point in points {
            guard let timestamp = UnixTimestamp.seconds(point.t) else { continue }
            byTimestamp[timestamp] = TrafficSample(
                timestamp: timestamp,
                inbound: max(0, point.inbound ?? 0),
                outbound: max(0, point.out ?? 0)
            )
        }
        return byTimestamp.values.sorted { $0.timestamp < $1.timestamp }
    }

    static func visible(_ samples: [TrafficSample], range: TrafficRange) -> [TrafficSample] {
        guard let seconds = range.seconds, let newest = samples.last?.timestamp else { return samples }
        let cutoff = newest - seconds
        return samples.filter { $0.timestamp >= cutoff }
    }

    /// Dispatches to the aggregation the range is drawn with. One entry point so
    /// a cache and a view can never disagree about which bucketing a range uses.
    static func buckets(from samples: [TrafficSample], range: TrafficRange) -> [TrafficBucket] {
        switch range {
        case .day:
            return hourlyBuckets(from: samples).map(TrafficBucket.hour)
        case .week, .month:
            return dailyBuckets(from: samples).map(TrafficBucket.day)
        case .all:
            return monthlyBuckets(from: samples).map(TrafficBucket.month)
        }
    }

    /// Fill normal gaps, but keep real measurements in a sparse series if
    /// outlying dates would otherwise create thousands of blank entries.
    private static func aggregate(
        _ samples: [TrafficSample], by component: Calendar.Component, calendar: Calendar
    ) -> [(date: Date, inbound: Int, outbound: Int)] {
        var sums: [Date: (inbound: Int, outbound: Int)] = [:]
        for sample in samples {
            guard let interval = calendar.dateInterval(of: component, for: sample.date) else { continue }
            let current = sums[interval.start] ?? (0, 0)
            sums[interval.start] = (TrafficBytes.add(current.0, sample.inbound),
                                    TrafficBytes.add(current.1, sample.outbound))
        }
        guard var cursor = sums.keys.min(), let end = sums.keys.max() else { return [] }
        let maxBuckets = 2_048
        if let span = calendar.dateComponents([component], from: cursor, to: end).value(for: component),
           span < maxBuckets {
            for _ in 0..<maxBuckets {
                if cursor >= end { break }
                if sums[cursor] == nil { sums[cursor] = (0, 0) }
                guard let next = calendar.date(byAdding: component, value: 1, to: cursor), next > cursor else { break }
                cursor = next
            }
        }
        return sums.sorted { $0.key < $1.key }.map { ($0.key, $0.value.inbound, $0.value.outbound) }
    }

    static func dailyBuckets(from samples: [TrafficSample], calendar: Calendar = .current) -> [DailyBucket] {
        aggregate(samples, by: .day, calendar: calendar).map {
            DailyBucket(day: $0.date, inbound: $0.inbound, outbound: $0.outbound)
        }
    }

    static func hourlyBuckets(from samples: [TrafficSample], calendar: Calendar = .current) -> [HourlyBucket] {
        aggregate(samples, by: .hour, calendar: calendar).map {
            HourlyBucket(hourStart: $0.date, inbound: $0.inbound, outbound: $0.outbound)
        }
    }

    static func monthlyBuckets(from samples: [TrafficSample], calendar: Calendar = .current) -> [MonthlyBucket] {
        aggregate(samples, by: .month, calendar: calendar).map {
            MonthlyBucket(month: $0.date, inbound: $0.inbound, outbound: $0.outbound)
        }
    }

    static func nearest(to date: Date, in samples: [TrafficSample]) -> TrafficSample? {
        let target = Int(date.timeIntervalSince1970)
        return samples.min {
            abs($0.timestamp - target) < abs($1.timestamp - target)
        }
    }

    /// Nominal bucket count for a range. A rolling window (exactly 7×86_400s back
    /// from the newest sample) starts mid-day, so aggregation yields one extra
    /// partial leading bucket. That bucket is real traffic, but it has no axis
    /// label and makes the chart's total disagree with the mini card's.
    static func bucketLimit(for range: TrafficRange) -> Int? {
        switch range {
        case .day: 24
        case .week: 7
        case .month: 30
        case .all: nil
        }
    }

    /// Trims to the nominal bucket count so every surface that reports a range
    /// sums the same buckets. `nil` limit (`.all`) keeps the full history.
    static func trimmed<T>(_ buckets: [T], for range: TrafficRange) -> [T] {
        guard let limit = bucketLimit(for: range), buckets.count > limit else { return buckets }
        return Array(buckets.suffix(limit))
    }

    /// Totals derived from the same buckets the chart draws, so the summary row
    /// can never disagree with the plotted series.
    static func summary(for buckets: [TrafficBucket]) -> TrafficSummary {
        var inboundTotal = 0
        var outboundTotal = 0
        var peak = 0
        var combinedPeak = 0
        for bucket in buckets {
            inboundTotal = TrafficBytes.add(inboundTotal, bucket.inbound)
            outboundTotal = TrafficBytes.add(outboundTotal, bucket.outbound)
            peak = max(peak, max(bucket.inbound, bucket.outbound))
            combinedPeak = max(combinedPeak, TrafficBytes.add(bucket.inbound, bucket.outbound))
        }
        return TrafficSummary(
            inboundTotal: inboundTotal,
            outboundTotal: outboundTotal,
            peak: peak,
            combinedPeak: combinedPeak
        )
    }

    static func axisDates(
        for samples: [TrafficSample],
        range: TrafficRange,
        calendar inputCalendar: Calendar = .current
    ) -> [Date] {
        guard let first = samples.first, let last = samples.last else { return [] }
        var calendar = inputCalendar
        calendar.locale = Locale(identifier: "zh_CN")
        let start = first.date
        let end = last.date
        guard start < end else { return [start] }

        // Malformed input must not allocate one axis mark per hour / month indefinitely.
        let maxTicks = 512
        let longestStep: TimeInterval = switch range {
        case .day: 4 * 3600
        case .week: 25 * 3600
        case .month: 8 * 86_400
        case .all: 32 * 86_400
        }
        if end.timeIntervalSince(start) >= Double(maxTicks - 1) * longestStep { return [start, end] }
        var ticks: [Date] = []

        func appendSequence(from firstTick: Date, component: Calendar.Component, step: Int) {
            var tick = firstTick
            for _ in 0..<maxTicks {
                if tick > end { break }
                if tick >= start { ticks.append(tick) }
                guard let next = calendar.date(byAdding: component, value: step, to: tick), next > tick else { break }
                tick = next
            }
        }

        switch range {
        case .day:
            var tick = calendar.dateInterval(of: .hour, for: start)?.start ?? start
            let hour = calendar.component(.hour, from: tick)
            let hoursToGrid = (4 - hour % 4) % 4
            if hoursToGrid > 0 {
                tick = calendar.date(byAdding: .hour, value: hoursToGrid, to: tick) ?? tick
            }
            if tick < start {
                tick = calendar.date(byAdding: .hour, value: 4, to: tick) ?? tick
            }
            appendSequence(from: tick, component: .hour, step: 4)

        case .week:
            var tick = calendar.startOfDay(for: start)
            if tick < start {
                tick = calendar.date(byAdding: .day, value: 1, to: tick) ?? tick
            }
            appendSequence(from: tick, component: .day, step: 1)

        case .month:
            var tick = calendar.startOfDay(for: start)
            let weekday = calendar.component(.weekday, from: tick)
            let daysToMonday = (2 - weekday + 7) % 7
            tick = calendar.date(byAdding: .day, value: daysToMonday, to: tick) ?? tick
            if tick < start {
                tick = calendar.date(byAdding: .weekOfYear, value: 1, to: tick) ?? tick
            }
            appendSequence(from: tick, component: .weekOfYear, step: 1)

        case .all:
            let span = end.timeIntervalSince(start)
            let startComponents = calendar.dateComponents([.year, .month], from: start)
            guard var month = calendar.date(from: startComponents) else { return [start, end] }
            for _ in 0..<maxTicks {
                if month > end { break }
                let days = span <= 180 * 86_400 ? [1, 15] : [1]
                let monthComponents = calendar.dateComponents([.year, .month], from: month)
                for day in days {
                    var components = monthComponents
                    components.day = day
                    if let candidate = calendar.date(from: components), candidate >= start, candidate <= end {
                        ticks.append(candidate)
                    }
                }
                guard let next = calendar.date(byAdding: .month, value: 1, to: month), next > month else { break }
                month = next
            }
        }

        if ticks.isEmpty || ticks.count >= maxTicks { return [start, end] }
        if ticks.count == 1 {
            return ticks[0] == start ? [ticks[0], end] : [start, ticks[0]]
        }
        return ticks
    }

    static func summary(for samples: [TrafficSample]) -> TrafficSummary {
        let inboundTotal = samples.reduce(into: 0) { total, sample in
            total = TrafficBytes.add(total, sample.inbound)
        }
        let outboundTotal = samples.reduce(into: 0) { total, sample in
            total = TrafficBytes.add(total, sample.outbound)
        }
        let peak = samples.map(\.peak).max() ?? 0
        let combinedPeak = samples.map { TrafficBytes.add($0.inbound, $0.outbound) }.max() ?? 0
        return TrafficSummary(
            inboundTotal: inboundTotal,
            outboundTotal: outboundTotal,
            peak: peak,
            combinedPeak: combinedPeak
        )
    }

    static func summary(for buckets: [HourlyBucket]) -> TrafficSummary {
        let inboundTotal = buckets.reduce(into: 0) { total, bucket in
            total = TrafficBytes.add(total, bucket.inbound)
        }
        let outboundTotal = buckets.reduce(into: 0) { total, bucket in
            total = TrafficBytes.add(total, bucket.outbound)
        }
        let peak = buckets.map { max($0.inbound, $0.outbound) }.max() ?? 0
        let combinedPeak = buckets.map { TrafficBytes.add($0.inbound, $0.outbound) }.max() ?? 0
        return TrafficSummary(
            inboundTotal: inboundTotal,
            outboundTotal: outboundTotal,
            peak: peak,
            combinedPeak: combinedPeak
        )
    }

    static func valueLabel(_ bytes: Int) -> String {
        let value = Double(max(0, bytes))
        let gib = 1_073_741_824.0
        let mib = 1_048_576.0
        let kib = 1_024.0
        if value >= gib { return String(format: "%.2f GB", value / gib) }
        if value >= mib { return String(format: "%.1f MB", value / mib) }
        if value >= kib { return String(format: "%.1f KB", value / kib) }
        return "\(Int(value)) B"
    }

    /// Round a chart maximum up to a 1/2/5 step in GiB (or MiB below
    /// 1 GiB), so axis labels land on whole figures — the mini chart
    /// used to label its raw peak, e.g. 55 GB over 28 GB, which reads
    /// as noise rather than a scale (seen 2026-12-16). Bars scale to
    /// the rounded maximum, so heights stay honest against the labels.
    static func niceAxisMaximum(_ bytes: Double) -> Double {
        guard bytes.isFinite else { return 1_048_576 }
        let gib = 1_073_741_824.0
        let mib = 1_048_576.0
        let unit = bytes >= gib ? gib : mib
        let value = max(1, bytes / unit)
        var step = 1.0
        while step * 10 <= value { step *= 10 }
        for multiplier in [1.0, 2.0, 5.0, 10.0] where value <= step * multiplier {
            return min(Double.greatestFiniteMagnitude, step * multiplier * unit)
        }
        return min(Double.greatestFiniteMagnitude, step * 10 * unit)
    }

    static func axisLabel(_ bytes: Double) -> String {
        let value = max(0, bytes)
        let gib = 1_073_741_824.0
        let mib = 1_048_576.0
        let kib = 1_024.0
        if value >= gib { return String(format: value >= 10 * gib ? "%.0f GB" : "%.1f GB", value / gib) }
        if value >= mib { return String(format: value >= 10 * mib ? "%.0f MB" : "%.1f MB", value / mib) }
        if value >= kib { return String(format: "%.0f KB", value / kib) }
        return value == 0 ? "0" : "\(Int(value)) B"
    }
}
