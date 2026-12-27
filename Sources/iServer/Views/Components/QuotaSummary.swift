import SwiftUI

/// Shared by Overview and Server. The ring always describes *used* traffic.
/// The adjacent headline describes the remaining allowance.
struct QuotaSummary: View {
    @Environment(AppModel.self) private var model
    private var bwh: BWHOverview? { model.overview.bwh }
    private var remaining: Int? {
        guard let used = bwh?.usedBytes, let limit = bwh?.quotaBytes, limit > 0 else { return nil }
        return max(0, limit - used)
    }
    private var today: String {
        guard let points = model.overview.bwhHistory,
              let total = TrafficChartData.todayTotal(from: points) else { return "—" }
        return TrafficChartData.valueLabel(total)
    }

    var body: some View {
        let progress = (bwh?.usedPercent ?? 0) / 100
        let tint = UsageRing.color(for: progress, forecast: model.forecast?.verdict)
        HStack(spacing: 24) {
            RingMeter(
                progress: progress,
                label: ByteFormat.percent(bwh?.usedPercent),
                tint: tint,
                track: tint.opacity(0.12),
                size: 106, lineWidth: 10, labelSize: 23
            )
            .padding(5)

            VStack(alignment: .leading, spacing: 4) {
                Text("剩余流量")
                    .font(.headline)
                HeroFigureText(value: ByteFormat.string(remaining), size: 34)
                Text("已用 \(ByteFormat.string(bwh?.usedBytes))，共 \(ByteFormat.string(bwh?.quotaBytes))")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            detail("今日用量", value: today, note: model.forecast.map {
                "日均 \(TrafficChartData.valueLabel($0.dailyAverageBytes))"
            })
            detail("距重置", value: ByteFormat.daysLeft(resetAt: bwh?.resetAt), note: ByteFormat.resetDate(bwh?.resetAt))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        if let forecast = model.forecast {
            ForecastStrip(forecast: forecast)
        }
    }

    private func detail(_ title: String, value: String, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            HeroFigureText(value: value, size: 23)
            Text(note ?? " ")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(minWidth: 105, maxWidth: 166, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
