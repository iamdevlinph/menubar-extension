import SwiftUI

/// Same compact, nonactivating presentation as Ice Bar (Jordan Baird, GPL-3.0).
@MainActor
final class TrayPanel: NSPanel {
    private let bar: BarController
    private let display: CGRect
    private let anchor: CGRect?
    private let margin: CGFloat = 5

    init(bar: BarController, screen: NSScreen, anchor: CGRect?) {
        self.bar = bar
        self.display = screen.frame
        self.anchor = anchor
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        setAccessibilityLabel("Hidden menu bar icons")
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { bar.closeTray() }

    func present(keyboard: Bool = false) {
        let view = TrayHostingView(rootView: RowView(bar: bar, maximumWidth: display.width - 2 * margin,
                                                   keyboard: keyboard) { [weak self] size in
            self?.position(size)
        })
        contentView = view
        position(view.fittingSize)
        orderFrontRegardless()
        if keyboard { makeKey() }
    }

    private func position(_ size: CGSize) {
        let left = display.minX + margin
        let right = display.maxX - margin - size.width
        let x = min(right, max(left, (anchor?.midX ?? display.maxX) - size.width / 2))
        let top = anchor?.minY ?? (display.maxY - NSStatusBar.system.thickness)
        let frame = CGRect(origin: CGPoint(x: x.rounded(), y: top - size.height - margin), size: size)
        if self.frame != frame { setFrame(frame, display: true) }
    }
}

private final class TrayHostingView: NSHostingView<RowView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
