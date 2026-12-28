import SwiftUI

/// Physical edges of the viewport whose content continues offscreen.
/// Ignore fractional-point rounding and elastic overscroll on a fitting row.
struct ScrollEdges: Equatable {
    let start: Bool
    let end: Bool

    init(offset: CGFloat = 0, length: CGFloat = 0, viewport: CGFloat = 0) {
        let overflows = viewport > 0 && length > viewport + 0.5
        start = overflows && offset < -0.5
        end = overflows && offset + length > viewport + 0.5
    }

    init(row: CGRect?, viewport: CGRect?) {
        guard let row, let viewport else { self.init(); return }
        self.init(offset: row.minX - viewport.minX, length: row.width, viewport: viewport.width)
    }
}

/// Fade just the scrolling layer so the background, border and drop guide
/// remain crisp in both appearances. This mask never intercepts input.
struct ScrollFade: View {
    let axis: Axis
    let edges: ScrollEdges

    var body: some View {
        GeometryReader { proxy in
            let horizontal = axis == .horizontal
            let length = horizontal ? proxy.size.width : proxy.size.height
            let part = min(0.45, 36 / max(1, length))
            LinearGradient(stops: [
                .init(color: .black.opacity(edges.start ? 0.08 : 1), location: 0),
                .init(color: .black, location: part),
                .init(color: .black, location: 1 - part),
                .init(color: .black.opacity(edges.end ? 0.08 : 1), location: 1)
            ], startPoint: horizontal ? UnitPoint(x: 0, y: 0.5) : .top,
               endPoint: horizontal ? UnitPoint(x: 1, y: 0.5) : .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
