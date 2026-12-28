import AppKit
import BarCore

/// Only the modifier state is observed. Drag events belong to our own small
/// highlighted windows and never begin a native "remove from menu bar" drag.
@MainActor
final class OptionDrag {
    private weak var bar: BarController?
    private var global: Any?
    private var local: Any?
    private var handles: [NSPanel] = []
    private var prompt: NSPanel?
    private var expiration: DispatchWorkItem?
    private var active: Extra?
    private var initialPoint = CGPoint.zero
    private var region: MenuBarRegion?

    static func requested(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.option, .command, .control, .shift]) == .option
    }

    func start(_ bar: BarController) {
        guard global == nil, local == nil else { return }
        self.bar = bar
        global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .leftMouseUp]) { [weak self] event in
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
        if event.type == .leftMouseUp {
            // Notice a manual Command-drag, even when our own divider stayed put.
            if event.modifierFlags.contains(.command),
               NSScreen.screens.contains(where: { MenuBarRegion($0).strip.contains(NSEvent.mouseLocation) }) {
                bar?.nativePositionChanged()
            }
            return
        }
        if !Self.requested(event.modifierFlags) {
            cancel()
        } else if handles.isEmpty, NSEvent.pressedMouseButtons == 0 {
            showHandles()
        }
    }

    private func showHandles() {
        guard let bar, bar.optionDragEnabled, bar.trusted, !bar.moving, !bar.folding,
              !bar.shortcuts.recording, let primary = NSScreen.screens.first, Access.granted else { return }
        let regions = NSScreen.screens.map { MenuBarRegion($0) }
        let windows = StatusWindow.visible()
        var used = Set<Int64>()
        for item in bar.items where item.available && !bar.layout.inRow(item.id) {
            guard let point = item.center,
                  let source = StatusWindow.match(item, in: windows),
                  used.insert(source.id).inserted else { continue }
            for area in regions {
                guard let frame = area.statusFrame(at: point, primaryTop: primary.frame.maxY) else { continue }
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
        // A missing flagsChanged event must never leave a handle over another app.
        guard !handles.isEmpty else { return }
        let task = DispatchWorkItem { [weak self] in self?.cancel() }
        expiration = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: task)
    }

    private static func panel(_ frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

    private func showPrompt() {
        guard let item = active, let area = region else { return }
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
        let click = abs(point.x - initialPoint.x) < 4 && abs(point.y - initialPoint.y) < 4
        cancel()
        if area.acceptsDrop(point) {
            bar?.transfer(item, hidden: true, fromMenuBar: true)
        } else if click {
            bar?.open(item)
        }
    }

    func cancel() {
        active = nil
        region = nil
        expiration?.cancel()
        expiration = nil
        prompt?.orderOut(nil)
        prompt = nil
        handles.forEach { $0.orderOut(nil) }
        handles.removeAll()
    }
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
