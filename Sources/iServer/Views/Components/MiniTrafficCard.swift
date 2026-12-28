import SwiftUI

struct MiniTrafficCard: View {
    let points: [HistoryPoint]
    var onOpen: (() -> Void)? = nil

    @State private var sampleCache = TrafficSampleCache()
    @State private var hoveredDay: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var buckets: [DailyBucket] {
        sampleCache.buckets(for: points, range: .week).compactMap { bucket in
            guard case .day(let day) = bucket else { return nil }
            return day
        }
    }

    private var hoveredBucket: DailyBucket? {
        guard let hoveredDay else { return nil }
        return buckets.first { Calendar.current.isDate($0.day, inSameDayAs: hoveredDay) }
    }

    private var inboundTotal: Int {
        buckets.reduce(0) { saturatingAdd($0, $1.inbound) }
    }

    private var outboundTotal: Int {
        buckets.reduce(0) { saturatingAdd($0, $1.outbound) }
    }

    private var maxValue: Int {
        max(1, buckets.map { max($0.inbound, $0.outbound) }.max() ?? 0)
    }

    private var axisMaximum: Double {
        Self.compactAxisMaximum(Double(maxValue))
    }

    private var dayTotal: Int {
        buckets.reduce(0) { saturatingAdd($0, saturatingAdd($1.inbound, $1.outbound)) }
    }

    private var peakDay: DailyBucket? {
        buckets.max {
            saturatingAdd($0.inbound, $0.outbound) < saturatingAdd($1.inbound, $1.outbound)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            bars
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "近 7 天流量") {
                if let onOpen {
                    PanelLink(title: "流量趋势", action: onOpen)
                        .help("打开流量趋势")
                }
            }
            HStack(spacing: 10) {
                if let bucket = hoveredBucket {
                    Text(dayLabel(bucket.day))
                        .font(Theme.ui(12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                    legend("下载", value: bucket.inbound, color: Theme.chartDownload)
                    legend("上传", value: bucket.outbound, color: Theme.chartUpload)
                } else {
                    legend("下载", value: inboundTotal, color: Theme.chartDownload)
                    legend("上传", value: outboundTotal, color: Theme.chartUpload)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 18)
        }
    }

    /// Solid circle dot swatch for both Download and Upload (no hollow box).
    private func legend(_ title: String, value: Int, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7.5, height: 7.5)
            Text(title)
                .font(Theme.label)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            Text(TrafficChartData.valueLabel(value))
                .font(Theme.figure(12.5, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }

    /// Single-pass read-only `GeometryReader` (zero `@State` mutation during layout,
    /// eliminating any `onGeometryChange` height feedback loop inside `.fixedSize(vertical: true)`).
    private var bars: some View {
        VStack(spacing: 7) {
            GeometryReader { geo in
                let plotHeight = max(132, geo.size.height)
                let barWidth = min(38, max(14, (geo.size.width - 50) / 30))
                HStack(alignment: .top, spacing: 8) {
                    VStack(spacing: 0) {
                        scaleLabel(TrafficChartData.axisLabel(axisMaximum))
                        Spacer(minLength: 0)
                        scaleLabel(TrafficChartData.axisLabel(axisMaximum / 2))
                        Spacer(minLength: 0)
                        scaleLabel("0")
                    }
                    .frame(width: 42, height: plotHeight, alignment: .trailing)
                    .accessibilityHidden(true)

                    ZStack(alignment: .bottom) {
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(height: 1)
                        Rectangle()
                            .fill(Theme.hairline.opacity(0.7))
                            .frame(height: 1)
                            .offset(y: -plotHeight / 2)
                        HStack(alignment: .bottom, spacing: 5) {
                            ForEach(buckets) { bucket in
                                let isHovered = hoveredBucket?.id == bucket.id
                                HStack(alignment: .bottom, spacing: 3) {
                                    bar(height: barHeight(bucket.inbound, plotHeight: plotHeight), width: barWidth, color: Theme.chartDownload)
                                    bar(height: barHeight(bucket.outbound, plotHeight: plotHeight), width: barWidth, color: Theme.chartUpload)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .padding(.horizontal, 2)
                                .background(
                                    isHovered ? Theme.rowHover : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    if hovering {
                                        hoveredDay = bucket.day
                                    } else if hoveredDay == bucket.day {
                                        hoveredDay = nil
                                    }
                                }
                                .onTapGesture {
                                    onOpen?()
                                }
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovered)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("\(dayLabel(bucket.day))，下载 \(TrafficChartData.valueLabel(bucket.inbound))，上传 \(TrafficChartData.valueLabel(bucket.outbound))")
                            }
                        }
                        .frame(height: plotHeight, alignment: .bottom)
                    }
                }
            }
            .frame(minHeight: 148, maxHeight: .infinity)

            HStack(spacing: 5) {
                Color.clear
                    .frame(width: 45, height: 1)
                ForEach(buckets) { bucket in
                    let active = hoveredBucket?.id == bucket.id || isToday(bucket.day)
                    Text(dayLabel(bucket.day))
                        .font(Theme.ui(11, weight: active ? .semibold : .medium))
                        .foregroundStyle(
                            active ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Theme.secondaryText)
                        )
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func scaleLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.ui(11, weight: .medium))
            .foregroundStyle(Theme.secondaryText)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let bucket = hoveredBucket {
                stat(
                    title: "\(dayLabel(bucket.day))合计",
                    value: TrafficChartData.valueLabel(saturatingAdd(bucket.inbound, bucket.outbound))
                )
            } else if let peakDay {
                stat(
                    title: "峰值日 \(dayLabel(peakDay.day))",
                    value: TrafficChartData.valueLabel(saturatingAdd(peakDay.inbound, peakDay.outbound))
                )
            }
            Spacer(minLength: 6)
            stat(title: "7 天合计", value: TrafficChartData.valueLabel(dayTotal))
        }
        .frame(minHeight: 18)
    }

    private func stat(title: String, value: String) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(Theme.label)
                .foregroundStyle(Theme.secondaryText)
                .monospacedDigit()
                .lineLimit(1)
            Text(value)
                .font(Theme.figure(12.5, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }

    private func bar(height: CGFloat, width: CGFloat, color: Color) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: 3.5, topTrailingRadius: 3.5, style: .continuous)
            .fill(color)
            .frame(minWidth: 4, idealWidth: width, maxWidth: width, minHeight: height, maxHeight: height)
    }

    private func barHeight(_ value: Int, plotHeight: CGFloat) -> CGFloat {
        let ratio = min(1, max(0, Double(value) / axisMaximum))
        return max(3, CGFloat(ratio) * plotHeight)
    }

    private static func compactAxisMaximum(_ bytes: Double) -> Double {
        let gib = 1_073_741_824.0
        let mib = 1_048_576.0
        let unit = bytes >= gib ? gib : mib
        let padded = max(1, (bytes * 1.08) / unit)
        var step = 1.0
        while step * 10 <= padded { step *= 10 }
        for multiplier in [1.0, 1.2, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0] where padded <= step * multiplier {
            return step * multiplier * unit
        }
        return step * 10 * unit
    }

    private func isToday(_ date: Date) -> Bool {
        Calendar.current.isDateInToday(date)
    }

    private func dayLabel(_ date: Date) -> String {
        if isToday(date) { return "今日" }
        return DateFormats.string("M/d", date)
    }

    private func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
        let (result, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int.max : result
    }
}
