import AppKit
import BarCore

/// AppKit uses a bottom-left origin. AX coordinates start at the top of display one.
struct MenuBarRegion: Equatable, Sendable {
    let display: CGRect
    let strip: CGRect

    init(display: CGRect, topRight: CGRect?, thickness: CGFloat) {
        self.display = display
        let top = CGRect(x: display.minX, y: display.maxY - thickness, width: display.width, height: thickness)
        if let right = topRight, !right.isEmpty {
            strip = display.intersection(right)
        } else {
            strip = top
        }
    }

    @MainActor init(_ screen: NSScreen) {
        self.init(display: screen.frame, topRight: screen.auxiliaryTopRightArea,
                  thickness: NSStatusBar.system.thickness)
    }

    func contains(_ rect: CGRect) -> Bool {
        !rect.isEmpty && rect.minX >= strip.minX && rect.maxX <= strip.maxX
            && strip.minY <= rect.midY && rect.midY < strip.maxY
    }

    func acceptsDrop(_ point: CGPoint) -> Bool {
        display.contains(point) && point.y <= strip.minY - 12
    }

    func statusFrame(at center: CGPoint, primaryTop: CGFloat) -> CGRect? {
        let point = CGPoint(x: center.x, y: primaryTop - center.y)
        guard strip.contains(point) else { return nil }
        let size = min(22, strip.height)
        let frame = CGRect(x: point.x - size / 2, y: strip.midY - size / 2, width: size, height: size)
        return contains(frame) ? frame : nil
    }

    // Leave space for a few icons to the left of the marker on a notched display.
    var dividerOffset: Int { min(440, max(1, Int(strip.width * 0.72))) }

    @MainActor static func region(for item: NSStatusItem) -> MenuBarRegion? {
        guard item.isVisible, let button = item.button, !button.isHidden,
              let window = button.window, window.isVisible else { return nil }
        return NSScreen.screens.map { MenuBarRegion($0) }.first { $0.contains(window.frame) }
    }
}

enum MenuBarControls {
    static let arrow = "MenubarExtension.Control"
    static let divider = "MenubarExtension.Divider"

    /// AppKit consults the per-app position hint when the status item is created.
    /// It may disregard it. Always measure the resulting windows before folding.
    static func prepare(_ defaults: UserDefaults, dividerOffset: Int, reset: Bool = false) {
        for (name, offset) in [(arrow, 0), (divider, max(1, dividerOffset))] {
            let key = "NSStatusItem Preferred Position " + name
            if reset || defaults.object(forKey: key) == nil { defaults.set(offset, forKey: key) }
        }
    }

    @MainActor static func marker() -> NSImage {
        // Text can be clipped by NSStatusBarButton's internal margins.
        let image = NSImage(size: NSSize(width: 12, height: 16), flipped: false) { bounds in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: CGRect(x: bounds.midX - 1.5, y: 0, width: 3, height: bounds.height),
                         xRadius: 1.5, yRadius: 1.5).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
