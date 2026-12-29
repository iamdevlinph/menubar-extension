import Foundation

/// The controls can temporarily belong to different Spaces. Only change the
/// spacer when both controls are reachable and immediately next to each other.
enum SpacerPlacement: Equatable {
    case unsettled
    case expand(CGFloat)
    case hidden

    init(ready: Bool, length: CGFloat, actualWidth: CGFloat, displayWidth: CGFloat) {
        guard ready, displayWidth.isFinite, displayWidth > 0 else {
            self = .unsettled
            return
        }
        if length >= displayWidth && actualWidth >= displayWidth {
            self = .hidden
        } else {
            let width = max(10_000, displayWidth + 1_000)
            // AppKit can keep the requested length even when the window shrinks.
            // Change it by a point to force layout without retracting the spacer.
            self = .expand(length == width ? width + 1 : width)
        }
    }

    /// Give WindowServer a bounded chance to finish a transition. Missing frames
    /// never mean "Reveal Originals", even when the retry budget runs out.
    @MainActor
    static func restore(
        delays: [Duration] = [.milliseconds(150), .milliseconds(300), .milliseconds(600), .seconds(1)],
        read: () -> SpacerPlacement, expand: (CGFloat) -> Void
    ) async throws -> Bool {
        for delay in delays {
            try Task.checkCancellation()
            switch read() {
            case .hidden: return true
            case .expand(let width): expand(width)
            case .unsettled: break
            }
            try await Task.sleep(for: delay)
        }
        try Task.checkCancellation()
        return read() == .hidden
    }
}
