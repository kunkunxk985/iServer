import SwiftUI

/// A second copy restarts the feedback interval, even for the same item.
@MainActor
@Observable
final class CopyFeedback {
    private(set) var isVisible = false
    @ObservationIgnored private var reset: Task<Void, Never>?

    func show(for duration: Duration = .milliseconds(1400)) {
        reset?.cancel()
        isVisible = true
        reset = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    func clear() {
        reset?.cancel()
        reset = nil
        isVisible = false
    }

    deinit { reset?.cancel() }
}
