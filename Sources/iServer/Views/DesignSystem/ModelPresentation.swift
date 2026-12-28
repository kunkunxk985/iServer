import SwiftUI

/// Presentation rules for model types. These live in the view layer on purpose: the
/// models stay free of `SwiftUI`, and every page reads one definition instead of
/// re-deriving what "healthy" or "needs attention" looks like.
///
/// Status is never carried by colour alone — each tint has a text counterpart.

/// How a failed service request should be presented. Overview, VPS, and Clients each
/// used to carry their own copy of these four decisions, which is exactly how three
/// pages end up wording the same failure differently.
struct ServiceFailure {
    let title: String
    let message: String
    let icon: String
    let actionTitle: String
    /// True when retrying cannot help and the user has to fix the credentials first.
    let goesToSettings: Bool

    init(service: String, error: String, needsSettings: Bool) {
        goesToSettings = needsSettings
        if needsSettings {
            title = "\(service) 登录信息未通过"
            message = "当前保存的账号或密码已被面板拒绝。请重新输入网页登录使用的完整信息；不要连续重试。"
            icon = "lock.trianglebadge.exclamationmark"
            actionTitle = "前往设置"
        } else {
            title = "\(service) 连接失败"
            message = error
            icon = "wifi.exclamationmark"
            actionTitle = "重试"
        }
    }

    /// Same failure, worded for a banner that sits above data which is still on screen.
    var staleTitle: String { "\(title) · 数据可能已过期" }

    /// Runs the recovery this failure actually calls for, so no page has to re-decide
    /// whether a retry could possibly help.
    @MainActor
    func resolve(goToSettings: () -> Void, retry: @escaping () async -> Void) {
        if goesToSettings {
            goToSettings()
        } else {
            Task { await retry() }
        }
    }
}

extension BWHOverview {
    var healthLabel: String {
        let status = (self.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if status.isEmpty { return "状态未知" }
        let lowered = status.lowercased()
        if lowered == "running" { return "运行中" }
        if lowered == "stopped" { return "已停止" }
        return status
    }

    var healthTone: PillTone {
        let status = (self.status ?? "").lowercased()
        if status.contains("run") { return .success }
        if status.contains("stop") || status.contains("suspend") { return .danger }
        if status.isEmpty { return .neutral }
        return .warning
    }
}

extension TrafficForecast.Verdict {
    var tint: Color {
        switch self {
        case .safe: return ClientState.online.swiftColor
        case .tight: return ClientState.warn.swiftColor
        case .over: return ClientState.off.swiftColor
        }
    }

    /// Text/icon counterpart to `tint` for small glyphs on a panel: the
    /// base colours read 3.1–3.5:1 in light mode (Batch F).
    var textTint: Color {
        switch self {
        case .safe: return ClientState.online.textColor
        case .tight: return ClientState.warn.textColor
        case .over: return ClientState.off.textColor
        }
    }

    var icon: String {
        switch self {
        case .safe: return "checkmark.circle.fill"
        case .tight: return "exclamationmark.circle.fill"
        case .over: return "exclamationmark.triangle.fill"
        }
    }
}

extension ClientState {
    var swiftColor: Color {
        switch self {
        case .online: Theme.success
        case .warn: Theme.warning
        case .off: Theme.danger
        case .idle: .secondary
        }
    }

    /// Pill tone matching `swiftColor`, so the pill's word uses the darker
    /// text colour while the dot and wash keep the base colour (F1).
    var pillTone: PillTone {
        switch self {
        case .online: .success
        case .warn: .warning
        case .off: .danger
        case .idle: .neutral
        }
    }

    /// The state colour as small text: the pill text variants, which
    /// hold ≥4.5:1 in light mode where the base colours read 3.1–3.5:1
    /// (Batch F). Dots, bars and washes keep `swiftColor`.
    var textColor: Color {
        switch self {
        case .online: Theme.pillSuccessText
        case .warn: Theme.pillWarningText
        case .off: Theme.pillDangerText
        case .idle: Theme.tertiaryText
        }
    }
}

extension Client {
    var quotaTint: Color {
        quotaFraction < UsageThreshold.warn ? Theme.accent : UsageTint.color(for: quotaFraction)
    }

    func statusTitle(onlineUnknown: Bool) -> String {
        onlineUnknown && (state == .online || state == .idle) ? "未知" : state.title
    }

    func statusDescription(onlineUnknown: Bool) -> String {
        switch state {
        case .warn:
            let reason = expiryWarning ?? quotaPercentText.map { "配额已用 \($0)" } ?? "用量预警"
            let presence = onlineUnknown ? "在线状态未知" : (isConnected ? "在线" : "离线")
            return "\(presence)，\(reason)"
        case .off:
            return enable == false ? "已停用" : "已于 \(expiryLabel()) 到期"
        case .online, .idle:
            return onlineUnknown ? "在线状态未知" : state.title
        }
    }

    /// A recent timestamp is still useful if the live presence list is unavailable.
    func activityRecord(onlineUnknown: Bool) -> Client {
        guard onlineUnknown else { return self }
        var record = self
        record.online = nil
        return record
    }
}

struct ClientStatusLabel: View {
    let client: Client
    let onlineUnknown: Bool
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let uncertain = onlineUnknown && (client.state == .online || client.state == .idle)
        let title = client.statusTitle(onlineUnknown: onlineUnknown)
        let detail = client.statusDescription(onlineUnknown: onlineUnknown)
        let tone: PillTone = uncertain || client.state == .off ? .neutral : client.state.pillTone
        HStack(spacing: 6) {
            Circle().fill(tone.color).frame(width: 6, height: 6)
            Text(title)
                .font(.callout)
                .foregroundStyle(prominence == .increased ? Color.primary : (tone == .warning ? tone.textColor : Theme.secondaryText))
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .help(detail)
        .accessibilityLabel(client.state == .warn ? "预警，\(detail)" : "状态，\(detail)")
    }
}
