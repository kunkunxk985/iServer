import Foundation

/// Sizing hints only. NSTableView negotiates the final widths and handles drags.
enum ClientColumnShare {
    struct Column {
        let minimum: CGFloat
        let ideal: CGFloat
        var maximum: CGFloat?
    }

    // The initial widths must also fit the smallest pane after the card margins.
    // AppKit may keep the ideal widths and add a horizontal scroller on first load.
    static let status = Column(minimum: 54, ideal: 60, maximum: 112)
    static let name = Column(minimum: 106, ideal: 136)
    static let lastOnline = Column(minimum: 90, ideal: 96, maximum: 194)
    static let usage = Column(minimum: 76, ideal: 80, maximum: 172)
    static let quota = Column(minimum: 93, ideal: 102, maximum: 224)
    static let copy = Column(minimum: 28, ideal: 28, maximum: 28)

    static let columns = [status, name, lastOnline, usage, quota, copy]
}
