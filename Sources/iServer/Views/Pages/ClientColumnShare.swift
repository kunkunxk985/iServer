import Foundation

/// Sizing hints only. NSTableView negotiates the final widths and handles drags.
enum ClientColumnShare {
    struct Column {
        let minimum: CGFloat
        let ideal: CGFloat
        var maximum: CGFloat?
    }

    static let status = Column(minimum: 54, ideal: 68, maximum: 112)
    static let name = Column(minimum: 106, ideal: 175)
    static let lastOnline = Column(minimum: 90, ideal: 104, maximum: 194)
    static let usage = Column(minimum: 76, ideal: 88, maximum: 172)
    static let quota = Column(minimum: 93, ideal: 112, maximum: 224)
    static let copy = Column(minimum: 28, ideal: 28, maximum: 28)

    static let columns = [status, name, lastOnline, usage, quota, copy]
}
