import AppKit
import BarCore
import SwiftUI

/// The native scroll view owns the whole drop zone, including empty space.
struct EditorLane<Content: View>: View {
    let entries: [Extra]
    let enabled: Bool
    let focus: (String) -> Void
    let move: (Extra, Int) -> Void
    let content: (String?, Int?) -> Content
    @State private var source: String?
    @State private var gap: Int?
    @State private var offset: CGFloat = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let width = CGFloat(entries.count) * RowDrop.pitch
        GeometryReader { proxy in
            let viewport = proxy.size.width
            let edges = ScrollEdges(offset: -offset, length: width + 2 * EditorScroll.inset, viewport: viewport)
            NativeLane(entries: entries, enabled: enabled, focus: focus, move: move,
                       source: $source, gap: $gap, offset: $offset, content: content(source, gap))
                .mask { ScrollFade(edges: edges) }
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(alignment: .leading) {
                    if let gap {
                        let x = EditorScroll.inset + CGFloat(gap) * RowDrop.pitch - offset
                        Capsule().fill(Color.accentColor).frame(width: 3, height: 32)
                            .offset(x: min(max(x, 5), viewport - 5) - 1.5)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    shape.strokeBorder(gap == nil ? Color.primary.opacity(0.10) : Color.accentColor,
                                       lineWidth: gap == nil ? 1 : 2)
                        .allowsHitTesting(false)
                    if entries.isEmpty && gap == nil {
                        Image(systemName: "plus").foregroundStyle(.tertiary).accessibilityHidden(true).allowsHitTesting(false)
                    }
                }
                .clipShape(shape)
        }
        .frame(height: 60)
    }
}

private struct NativeLane<Content: View>: NSViewRepresentable {
    let entries: [Extra]
    let enabled: Bool
    let focus: (String) -> Void
    let move: (Extra, Int) -> Void
    @Binding var source: String?
    @Binding var gap: Int?
    @Binding var offset: CGFloat
    let content: Content

    func makeNSView(context: Context) -> EditorScroll {
        let scroll = EditorScroll()
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        scroll.documentView = host
        scroll.updateOffset = { offset = $0 }
        scroll.updateSource = { source = $0 }
        scroll.updateGap = { gap = $0 }
        return scroll
    }

    func updateNSView(_ scroll: EditorScroll, context: Context) {
        scroll.entries = entries
        scroll.enabled = enabled
        scroll.focus = focus
        scroll.move = move
        (scroll.documentView as? NSHostingView<Content>)?.rootView = content
        scroll.documentView?.setFrameSize(NSSize(width: CGFloat(entries.count) * RowDrop.pitch + 2 * EditorScroll.inset, height: 60))
    }
}

// Native drag session and insertion destinations inspired by Ice's LayoutBar (Jordan Baird, GPL-3.0).
final class EditorScroll: NSScrollView, NSDraggingSource {
    static let inset: CGFloat = 10
    private static let type = NSPasteboard.PasteboardType("ph.devlin.MenubarExtension.icon")
    var entries: [Extra] = []
    var enabled = true
    var focus: ((String) -> Void)?
    var move: ((Extra, Int) -> Void)?
    var updateGap: ((Int?) -> Void)?
    var updateSource: ((String?) -> Void)?
    var updateOffset: ((CGFloat) -> Void)?
    private var pressed: Extra?
    private var dragging: Extra?
    private var lastScroll: TimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        horizontalScrollElasticity = .automatic
        verticalScrollElasticity = .none
        registerForDraggedTypes([Self.type])
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func scrolled() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            updateOffset?(contentView.bounds.minX)
        }
    }

    // Leave contextual menus, hover and keyboard actions to the hosted SwiftUI tiles.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit != nil, let event = NSApp.currentEvent, event.type == .leftMouseDown,
           !event.modifierFlags.contains(.control), item(at: event.locationInWindow) != nil { return self }
        return hit
    }

    func item(at location: NSPoint) -> Extra? {
        let point = contentView.convert(location, from: nil)
        guard enabled, contentView.bounds.contains(point), point.x >= Self.inset,
              point.y >= Self.inset, point.y < Self.inset + RowDrop.pitch else { return nil }
        let index = Int((point.x - Self.inset) / RowDrop.pitch)
        return entries.indices.contains(index) ? entries[index] : nil
    }

    override func mouseDown(with event: NSEvent) {
        pressed = item(at: event.locationInWindow)
        if let pressed { focus?(pressed.id) }
    }

    override func mouseUp(with event: NSEvent) { pressed = nil }

    override func mouseDragged(with event: NSEvent) {
        guard enabled, let pressed, let documentView,
              let index = entries.firstIndex(where: { $0.id == pressed.id && $0.owner == pressed.owner }) else { return }
        let rect = CGRect(x: Self.inset + CGFloat(index) * RowDrop.pitch, y: Self.inset,
                          width: RowDrop.pitch, height: RowDrop.pitch)
        guard let bitmap = documentView.bitmapImageRepForCachingDisplay(in: rect) else { return }
        documentView.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size)
        image.addRepresentation(bitmap)
        let marker = NSPasteboardItem()
        marker.setData(Data(), forType: Self.type)
        let item = NSDraggingItem(pasteboardWriter: marker)
        item.setDraggingFrame(convert(rect, from: documentView), contents: image)
        moveLog.notice("Drag started")
        dragging = pressed
        self.pressed = nil
        updateSource?(pressed.id)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        moveLog.notice("Drag ended accepted=\(operation.contains(.move))")
        dragging = nil
        updateSource?(nil)
    }

    private func target(for item: Extra, from source: EditorScroll, at location: NSPoint) -> RowDrop? {
        guard enabled, source.enabled, let window, window === source.window,
              source.entries.contains(where: { $0.id == item.id && $0.owner == item.owner }) else { return nil }
        return RowDrop(at: contentView.convert(location, from: nil), viewport: contentView.bounds,
                       contentX: Self.inset, count: entries.count,
                       source: entries.firstIndex { $0.id == item.id })
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let source = sender.draggingSource as? EditorScroll, let item = source.dragging,
              let drop = target(for: item, from: source, at: sender.draggingLocation) else {
            updateGap?(nil)
            return []
        }
        let x = convert(sender.draggingLocation, from: nil).x
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastScroll > 0.12, x < 24 || x > bounds.maxX - 24 {
            let delta = x < 24 ? -RowDrop.pitch : RowDrop.pitch
            let limit = max(0, contentView.documentRect.width - contentView.bounds.width)
            contentView.scroll(to: CGPoint(x: min(limit, max(0, contentView.bounds.minX + delta)), y: 0))
            lastScroll = now
            updateGap?(target(for: item, from: source, at: sender.draggingLocation)?.gap)
        } else {
            updateGap?(drop.gap)
        }
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { updateGap?(nil) }
    override func draggingEnded(_ sender: NSDraggingInfo) { updateGap?(nil) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        updateGap?(nil)
        guard let source = sender.draggingSource as? EditorScroll, let item = source.dragging else { return false }
        return performDrop(item, from: source, at: sender.draggingLocation)
    }

    func performDrop(_ item: Extra, from source: EditorScroll, at location: NSPoint) -> Bool {
        guard let move, let drop = target(for: item, from: source, at: location) else { return false }
        move(item, drop.index)
        return true
    }
}
