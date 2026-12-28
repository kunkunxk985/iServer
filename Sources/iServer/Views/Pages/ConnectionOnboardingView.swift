import AppKit
import SwiftUI

/// A successful connection goes directly to the overview. The optional
/// 3X-UI panel can be added later from Settings or Clients.
struct ConnectionOnboardingView: View {
    var onFinished: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 8) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 88, height: 88)
                            .accessibilityHidden(true)
                        Text("欢迎使用 iServer")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text("连接 Bandwagon，查看剩余流量和服务器状态。")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    BandwagonConnectionSheet(onSetupComplete: complete)
                }
                .frame(width: 400)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func complete() {
        LaunchOnboarding.markCompleted()
        onFinished()
    }
}
