import SwiftUI
import WebKit

/// The compact sheet and optional provider page share a single login attempt.
struct BandwagonVerificationSheet: View {
    @ObservedObject var login: BandwagonWebAuthCoordinator
    let view: WKWebView
    let cancel: () -> Void

    @State private var useWebsite = false
    @State private var input = ""
    @State private var loading = false
    @FocusState private var focused: Bool

    private var challenge: BandwagonVerification {
        if case .verificationRequired(let value) = login.phase { return value }
        return .continueLogin
    }

    private var reviewingResult: Bool { login.codeStatus == .review }

    private var canVerify: Bool {
        login.codeStatus.acceptsInput && input.contains { !$0.isWhitespace }
    }

    var body: some View {
        Group {
            if !login.isTimeoutPaused {
                ProgressView().frame(width: 384, height: 326)
            } else if reviewingResult && !useWebsite {
                resultSheet
            } else if challenge.usesCode && !useWebsite {
                codeSheet
            } else {
                websiteSheet
            }
        }
        .interactiveDismissDisabled()
        .onChange(of: challenge) { _, _ in
            input = ""
            useWebsite = false
        }
        .onDisappear { input = "" }
    }

    private var resultSheet: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(.tint)
            Text("确认登录结果")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("验证码已提交，但暂时无法确认登录结果。请查看当前页面。若已登录，请打开「Services」中的「My Services」。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("取消登录", action: cancel)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("查看登录结果") { useWebsite = true }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
        .padding(26)
        .frame(width: 384)
    }

    private var codeSheet: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                Image(systemName: challenge == .email ? "envelope.badge.fill" : "lock.shield.fill")
                    .font(.system(size: 38, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(challenge.title)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(challenge.guidance)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                TextField("验证码", text: $input)
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.plain)
                    .font(.system(size: 21, weight: .medium).monospacedDigit())
                    .tracking(input.isEmpty ? 0 : 3)
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .privacySensitive()
                    .disabled(!login.codeStatus.acceptsInput)
                    .frame(height: 48)
                    .padding(.horizontal, 16)
                    .glassEffect(.regular, in: .capsule)
                    .overlay { GlassFieldFocus(focused: focused) }
                    .accessibilityLabel("验证码")
                    .onSubmit(submit)
                    .onChange(of: login.codeStatus, initial: true) { _, status in
                        if status.acceptsInput { focused = true }
                    }
                codeFeedback
                    .font(.callout)
                    .frame(minHeight: 18)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 12) {
                Button("取消登录", action: cancel)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("验证", action: submit)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canVerify)
            }
            .controlSize(.large)
            HStack {
                Label(login.verificationSite, systemImage: "globe")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("在官网验证") {
                    input = ""
                    useWebsite = true
                }
                .buttonStyle(.link)
                .disabled(login.codeStatus == .checking)
                .help("打开当前验证页，查看帮助或重新发送验证码")
            }
            .font(.callout)
        }
        .padding(26)
        .frame(width: 384)
    }

    @ViewBuilder
    private var codeFeedback: some View {
        switch login.codeStatus {
        case .available, .invalid:
            if login.codeStatus == .invalid && input.isEmpty {
                Text("验证码有误，请重新输入。").foregroundStyle(Theme.pillDangerText)
            } else {
                Text("验证通过后会自动读取主机列表。").foregroundStyle(.secondary)
            }
        case .expired:
            Text("验证码已过期，请在官网重新获取。").foregroundStyle(Theme.pillWarningText)
        case .webpage:
            Text("官网需要进一步确认，请点按「在官网验证」。").foregroundStyle(.secondary)
        case .review:
            EmptyView()
        case .waiting, .checking:
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text(login.codeStatus == .checking ? "正在验证…" : "正在准备验证…")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func submit() {
        guard canVerify else { return }
        login.submitCode(&input)
    }

    private var websiteSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.title)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(reviewingResult ? "确认登录结果" : challenge.title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(reviewingResult ? "若已登录，请打开「Services」中的「My Services」。" : challenge.guidance)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VerificationPage(view: view)
                .frame(width: 640, height: 370)
                .clipShape(.rect(cornerRadius: 12))
                .onReceive(view.publisher(for: \.isLoading)) { loading = $0 }
            HStack(spacing: 8) {
                if loading { ProgressView().controlSize(.small) }
                Label(login.verificationSite, systemImage: "globe")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                Spacer()
                if challenge.usesCode && login.codeStatus.acceptsInput {
                    Button("返回输入验证码") { useWebsite = false }
                }
                Button("取消登录", action: cancel)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
    }
}

private struct VerificationPage: NSViewRepresentable {
    let view: WKWebView

    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
