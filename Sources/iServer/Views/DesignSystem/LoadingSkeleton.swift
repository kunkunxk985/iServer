import SwiftUI

/// Calm static placeholder blocks that mirror real panels while data is in flight.
/// Uses zero `.repeatForever` state animations inside `.onAppear` so mounting a
/// skeleton inside a drawer transition never collides with SwiftUI's parent transaction.
private struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var cornerRadius: CGFloat = Theme.controlRadius

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Theme.insetSurface)
            .frame(width: width, height: height)
            .opacity(0.82)
            .accessibilityHidden(true)
    }
}

/// The placeholder mirrors the new flat summary without recreating a second
/// set of custom cards and table controls.
struct OverviewLoadingSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 24) {
                Circle()
                    .stroke(Theme.insetSurface, lineWidth: 10)
                    .frame(width: 106, height: 106)
                    .padding(5)
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBlock(width: 52)
                    SkeletonBlock(width: 120, height: 28)
                    SkeletonBlock(width: 146)
                }
                Spacer()
                SkeletonBlock(width: 106, height: 38)
                SkeletonBlock(width: 106, height: 38)
            }
            SkeletonBlock(width: 260)
            Divider()
            HStack(spacing: 24) {
                SkeletonBlock(height: 240)
                VStack(spacing: 20) {
                    ForEach(0..<8, id: \.self) { _ in SkeletonBlock() }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载套餐和流量记录")
    }
}

struct VPSLoadingSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SkeletonBlock(width: 100, height: 16)
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 24) {
                    ForEach(0..<3, id: \.self) { _ in SkeletonBlock(height: 36) }
                }
            }
            Divider()
            SkeletonBlock(width: 156, height: 16)
            SkeletonBlock(height: 240)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载服务器信息")
    }
}

struct SubscriptionLinkSkeleton: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            SkeletonBlock(width: 112, height: 112, cornerRadius: Theme.controlRadius)
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBlock(width: 148, height: 11)
                SkeletonBlock(height: 48, cornerRadius: Theme.controlRadius)
                SkeletonBlock(width: 84, height: 26, cornerRadius: Theme.controlRadius)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载订阅链接")
    }
}
