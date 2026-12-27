import SwiftUI

/// Keep the forecast beside its underlying numbers. The reset date is already
/// displayed in QuotaSummary, so avoid showing the same date twice.
struct ForecastStrip: View {
    var forecast: TrafficForecast
    var now: Date = Date()

    private var exhaustDate: Date {
        now.addingTimeInterval(forecast.daysUntilExhausted * 86_400)
    }

    private var gapDays: Double {
        max(0, forecast.daysLeft - forecast.daysUntilExhausted)
    }

    private var leftoverAtReset: Int {
        let spent = Double(forecast.dailyAverageBytes) * forecast.daysLeft
        return max(0, forecast.remainingBytes - Int(min(spent, Double(Int.max))))
    }

    private var summaryText: String {
        switch forecast.verdict {
        case .over:
            guard forecast.remainingBytes > 0, forecast.daysUntilExhausted >= 1 else {
                return forecast.headline
            }
            return "按近 7 天用量，预计 \(DateFormats.string("M月d日", exhaustDate)) 用尽，比重置早 \(TrafficForecast.dayText(gapDays))"
        case .tight:
            return "按近 7 天用量，预计在重置日前后用尽"
        case .safe:
            if leftoverAtReset > 0 {
                return "按近 7 天用量，预计重置时还剩 \(TrafficChartData.valueLabel(leftoverAtReset))"
            }
            return forecast.headline
        }
    }

    private var summaryColor: Color {
        switch forecast.verdict {
        case .over: Theme.pillDangerText
        case .tight: Theme.pillWarningText
        case .safe: Theme.secondaryText
        }
    }

    var body: some View {
        Label {
            Text(summaryText)
                .foregroundStyle(summaryColor)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: forecast.verdict.icon)
                .foregroundStyle(forecast.verdict.textTint)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
