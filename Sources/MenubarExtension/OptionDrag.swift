import AppKit
import BarCore

/// Only the modifier state is observed. Drag events belong to our own small
/// highlighted windows and never begin a native "remove from menu bar" drag.
@MainActor
final class OptionDrag {
    private weak var bar: BarController?
    private var global: Any?
    private var local: Any?
    private var approach: Any?
    private var commandWasDown = false
    private var handles: [NSPanel] = []
    private var prompt: NSPanel?
    private var expiration: DispatchWorkItem?
    private var active: Extra?
    private var dragged = false
    private var initialPoint = CGPoint.zero
    private var region: MenuBarRegion?

    static func requested(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.option, .command, .control, .shift]) == .option
    }

    enum Result { case add, click, cancel }

    static func result(in region: MenuBarRegion, start: CGPoint, end: CGPoint,
                       dragged: Bool, modifiers: NSEvent.ModifierFlags) -> Result {
        guard requested(modifiers) else { return .cancel }
        if dragged && region.acceptsDrop(end) { return .add }
        if !dragged && abs(end.x - start.x) < 4 && abs(end.y - start.y) < 4 { return .click }
        return .cancel
    }

    func start(_ bar: BarController) {
        if !bar.optionDragEnabled { cancel() }
        guard global == nil, local == nil else { return }
        self.bar = bar
        global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.observe(event)
        }
        local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.observe(event)
            return event
        }
    }

    func stop() {
        cancel()
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
    }

    private func observe(_ event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        if commandWasDown && !command && NSScreen.screens.contains(where: {
            MenuBarRegion($0).strip.contains(NSEvent.mouseLocation)
        }) {
            bar?.nativePositionChanged()
        }
        commandWasDown = command
        if !Self.requested(event.modifierFlags) || bar?.optionDragEnabled != true {
            cancel()
        } else if handles.isEmpty, NSEvent.pressedMouseButtons == 0 {
            // Ordinary Option shortcuts must not light up the menu bar.
            if !approachingMenu(), approach == nil {
                approach = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                    guard Self.requested(NSEvent.modifierFlags) else { self?.cancel(); return }
                    _ = self?.approachingMenu()
                }
            }
            let task = DispatchWorkItem { [weak self] in self?.cancel() }
            expiration?.cancel()
            expiration = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: task)
        }
    }

    private func approachingMenu() -> Bool {
        guard NSScreen.screens.contains(where: {
            MenuBarRegion($0).strip.insetBy(dx: 0, dy: -36).contains(NSEvent.mouseLocation)
        }) else { return false }
        if let approach { NSEvent.removeMonitor(approach); self.approach = nil }
        showHandles()
        return true
    }

    private func showHandles() {
        guard let bar, bar.optionDragEnabled, bar.trusted, !bar.moving, !bar.folding,
              !bar.shortcuts.recording, let primary = NSScreen.screens.first, Access.granted else { return }
        let regions = NSScreen.screens.map { MenuBarRegion($0) }
        let windows = StatusWindow.visible()
        let pairs = bar.items.compactMap { item in
            StatusWindow.match(item, in: windows).map { (item, $0) }
        }
        let grouped = Dictionary(grouping: pairs, by: { $0.1.id })
        for candidates in grouped.values {
            guard candidates.count == 1, let (item, source) = candidates.first, let point = item.center,
                  !bar.layout.inRow(item.id) else { continue }
            for area in regions {
                guard let frame = area.statusFrame(at: point, primaryTop: primary.frame.maxY) else { continue }
                guard source.rect.width >= 12 else { continue }
                let panel = Self.panel(frame)
                let view = DragHandle(frame: NSRect(origin: .zero, size: frame.size))
                view.wantsLayer = true
                view.layer?.borderWidth = 2
                view.layer?.cornerRadius = 6
                view.layer?.borderColor = NSColor.systemBlue.cgColor
                view.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.14).cgColor
                view.toolTip = "Drag \(item.title) down to add it to the extension tray"
                view.begin = { [weak self] in
                    guard let self else { return }
                    guard StatusWindow.match(item, in: StatusWindow.visible()) == source else {
                        self.cancel()
                        self.bar?.nativePositionChanged()
                        return
                    }
                    self.active = item
                    self.region = area
                    self.initialPoint = NSEvent.mouseLocation
                }
                view.drag = { [weak self] in self?.showPrompt() }
                view.end = { [weak self] in self?.end() }
                panel.contentView = view
                panel.orderFrontRegardless()
                handles.append(panel)
                break
            }
        }
    }

    private static func panel(_ frame: NSRect) -> NSPanel {
        let panel = HighlightPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setFrame(frame, display: false)
        return panel
    }

    private func showPrompt() {
        guard let item = active, let area = region else { return }
        dragged = true
        let point = NSEvent.mouseLocation
        guard area.acceptsDrop(point) else {
            prompt?.orderOut(nil)
            return
        }
        if prompt == nil {
            let panel = Self.panel(CGRect(x: 0, y: 0, width: 246, height: 54))
            panel.ignoresMouseEvents = true
            let view = NSVisualEffectView(frame: NSRect(origin: .zero, size: panel.frame.size))
            view.material = .popover
            view.state = .active
            view.wantsLayer = true
            view.layer?.cornerRadius = 12
            view.layer?.masksToBounds = true
            let label = NSTextField(labelWithString: item.title)
            label.lineBreakMode = .byTruncatingTail
            label.font = .boldSystemFont(ofSize: 13)
            label.frame = NSRect(x: 14, y: 28, width: 218, height: 17)
            let detail = NSTextField(labelWithString: "Release to add to Extension tray")
            detail.font = .systemFont(ofSize: 12)
            detail.frame = NSRect(x: 14, y: 9, width: 218, height: 16)
            view.addSubview(label)
            view.addSubview(detail)
            panel.contentView = view
            panel.hasShadow = true
            prompt = panel
        }
        prompt?.setFrameOrigin(CGPoint(x: min(area.display.maxX - 254, max(area.display.minX + 8, point.x - 123)),
                                       y: max(area.display.minY + 8, point.y - 72)))
        prompt?.orderFrontRegardless()
    }

    private func end() {
        let point = NSEvent.mouseLocation
        guard let item = active, let area = region else { cancel(); return }
        let result = Self.result(in: area, start: initialPoint, end: point,
                                 dragged: dragged, modifiers: NSEvent.modifierFlags)
        cancel()
        switch result {
        case .add: bar?.transfer(item, hidden: true, fromMenuBar: true)
        case .click: bar?.open(item)
        case .cancel: break
        }
    }

    func cancel() {
        active = nil
        dragged = false
        region = nil
        if let approach { NSEvent.removeMonitor(approach); self.approach = nil }
        expiration?.cancel()
        expiration = nil
        prompt?.orderOut(nil)
        prompt = nil
        handles.forEach { $0.orderOut(nil) }
        handles.removeAll()
    }
}

// Status items sit outside an ordinary window's visibleFrame.
private final class HighlightPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class DragHandle: NSView {
    var begin: (() -> Void)?
    var drag: (() -> Void)?
    var end: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if OptionDrag.requested(event.modifierFlags) { begin?() }
    }
    override func mouseDragged(with event: NSEvent) { drag?() }
    override func mouseUp(with event: NSEvent) { end?() }
}
