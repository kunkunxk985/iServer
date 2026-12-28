import SwiftUI

/// Shared by Overview and Server. The ring always describes *used* traffic.
/// The adjacent headline describes the remaining allowance.
struct QuotaSummary: View {
    @Environment(AppModel.self) private var model
    var stacked = false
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
        let metrics = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
            : AnyLayout(HStackLayout(spacing: 22))
        VStack(alignment: .leading, spacing: 12) {
            metrics {
                balance
                HStack(spacing: 18) {
                    detail("今日用量", value: today, note: model.forecast.map {
                        "日均 \(TrafficChartData.valueLabel($0.dailyAverageBytes))"
                    })
                    StatDivider(height: 42)
                    detail("距重置", value: ByteFormat.daysLeft(resetAt: bwh?.resetAt), note: ByteFormat.resetDate(bwh?.resetAt))
                }
                .frame(maxWidth: .infinity)
            }
            if let forecast = model.forecast {
                ForecastStrip(forecast: forecast)
            }
        }
    }

    private var balance: some View {
        let progress = (bwh?.usedPercent ?? 0) / 100
        let tint = UsageRing.color(for: progress, forecast: model.forecast?.verdict)
        return HStack(spacing: 18) {
            RingMeter(
                progress: progress,
                label: ByteFormat.percent(bwh?.usedPercent),
                tint: tint,
                track: tint.opacity(0.12),
                size: stacked ? 94 : 104, lineWidth: 10, labelSize: stacked ? 20 : 23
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
        .frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
