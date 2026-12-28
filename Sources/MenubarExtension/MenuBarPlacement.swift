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

    // Leave space for a few icons to the left of the chevron on a notched display.
    var dividerOffset: Int { min(300, max(2, Int(strip.width * 0.72))) }

    @MainActor static func region(for item: NSStatusItem) -> MenuBarRegion? {
        guard item.isVisible, let button = item.button, !button.isHidden,
              let window = button.window, window.isVisible else { return nil }
        return NSScreen.screens.map { MenuBarRegion($0) }.first { $0.contains(window.frame) }
    }
    static func boundary(chevron: CGRect, top: CGFloat) -> Boundary {
        let y = top - chevron.midY
        return Boundary(divider: CGPoint(x: chevron.midX, y: y),
                        toggle: CGPoint(x: chevron.maxX, y: y), tolerance: max(12, chevron.height / 2))
    }

    static func adjacent(spacer: CGRect, chevron: CGRect) -> Bool {
        abs(spacer.maxX - chevron.minX) <= 1 && abs(spacer.midY - chevron.midY) <= 1
    }
}

enum MenuBarControls {
    // Reuse the old dividing position so the same items stay hidden on upgrade.
    static let chevron = "MenubarExtension.Divider"
    static let spacer = "MenubarExtension.Spacer"

    static func prepare(_ defaults: UserDefaults, dividerOffset: Int, reset: Bool = false) {
        let key = "NSStatusItem Preferred Position " + chevron
        let saved = defaults.integer(forKey: key)
        let position = reset || saved <= 0 || saved >= Int.max ? max(1, dividerOffset) : saved
        defaults.set(position, forKey: key)
        defaults.set(position + 1, forKey: "NSStatusItem Preferred Position " + spacer)
    }
}
