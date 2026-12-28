import Foundation

/// All dimensions refer to the detail pane, after the sidebar and toolbar.
/// This also handles split screen, a collapsed sidebar and live resizing.
struct DashboardLayout {
    let size: CGSize

    var compact: Bool { size.width < 850 || size.height < 685 }
    var wide: Bool { size.width >= 1280 }
    var margin: CGFloat { wide ? 28 : (compact ? 12 : 18) }
    var gap: CGFloat { wide ? 20 : (compact ? 12 : 14) }
    var inset: CGFloat { wide ? 22 : (compact ? 14 : 16) }
    var width: CGFloat { min(1840, max(0, size.width - 2 * margin)) }

    /// Align the two right-hand panels in the overview.
    var rankingWidth: CGFloat { min(670, (width - gap) * 0.395) }

    /// Server specs and client details share the same secondary column.
    var summaryWidth: CGFloat { min(480, max(390, (width - gap) * 0.29)) }
    var clientTableWidth: CGFloat { wide ? width - gap - summaryWidth : width }
    var specRowPadding: CGFloat { min(22, max(12, (size.height - 650) / 30)) }

    var rankLimit: Int {
        if size.height < 685 { return 6 }
        if size.height < 820 { return 8 }
        if !wide { return 10 }
        return max(10, min(20, Int((size.height - 390) / 44)))
    }
}
