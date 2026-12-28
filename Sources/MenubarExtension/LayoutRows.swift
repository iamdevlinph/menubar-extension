import SwiftUI
import BarCore

/// An insertion marker uses the gap before the source has been removed.
/// The saved index uses the row after removal. Both are relative to the
/// scrolled content, but a drop must always be inside the visible viewport.
struct RowDrop: Equatable {
    static let pitch: CGFloat = 40
    let gap: Int
    let index: Int

    init?(at point: CGPoint, viewport: CGRect, contentX: CGFloat, count: Int, source: Int?) {
        guard viewport.contains(point), contentX.isFinite, count >= 0 else { return nil }
        let slot = ((point.x - contentX) / Self.pitch).rounded()
        let position = Int(min(max(slot, 0), CGFloat(count)))
        gap = position
        index = position - ((source.map { $0 < position } ?? false) ? 1 : 0)
    }
}

private enum Region: Hashable {
    case viewport(Bool)
    case content(Bool)
}

private struct RowBounds: PreferenceKey {
    static let defaultValue: [Region: CGRect] = [:]
    static func reduce(value: inout [Region: CGRect], nextValue: () -> [Region: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct Movement {
    let item: Extra
    let point: CGPoint
}

@MainActor
struct LayoutRows: View {
    @ObservedObject var bar: BarController
    @Namespace private var space
    @State private var frames: [Region: CGRect] = [:]
    @GestureState private var drag: Movement?
    @State private var hovered: String?
    @FocusState private var focused: String?

    private func measure(_ region: Region) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: RowBounds.self, value: [region: proxy.frame(in: .named(space))])
        }
    }

    private func drop(_ movement: Movement, tray: Bool, entries: [Extra]) -> RowDrop? {
        guard let viewport = frames[.viewport(tray)] else { return nil }
        let origin = frames[.content(tray)]?.minX ?? viewport.minX
        let source = entries.firstIndex { $0.id == movement.item.id }
        return RowDrop(at: movement.point, viewport: viewport, contentX: origin, count: entries.count, source: source)
    }

    private func finish(_ movement: Movement) {
        for tray in [false, true] {
            let entries = tray ? bar.row : bar.otherItems
            guard let target = drop(movement, tray: tray, entries: entries) else { continue }
            bar.transfer(movement.item, hidden: tray, index: target.index)
            return
        }
    }

    @ViewBuilder private func actions(_ item: Extra, tray: Bool, index: Int, count: Int) -> some View {
        if bar.layout.isShortcut(item.id) {
            Button("Try Hiding Original") { bar.transfer(item, hidden: true, retry: true) }
            Button("Remove Shortcut") { bar.transfer(item, hidden: false) }
        } else {
            Button(tray ? "Show in Menu Bar" : "Move to Extension Tray") { bar.transfer(item, hidden: !tray) }
        }
        Button("Move Left") { bar.transfer(item, hidden: tray, index: index - 1) }.disabled(index == 0)
        Button("Move Right") { bar.transfer(item, hidden: tray, index: index + 1) }.disabled(index + 1 >= count)
        if !item.available { Button("Forget Unavailable Icon") { bar.forget(item) } }
    }

    private func tile(_ item: Extra, tray: Bool, index: Int, count: Int) -> some View {
        let help = item.help(in: bar)
        return Badge(item: item, bar: bar, side: 28)
            .frame(width: RowDrop.pitch, height: 40)
            .background(hovered == item.id && drag == nil ? Color.accentColor.opacity(0.14) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .opacity(drag?.item.id == item.id ? 0.25 : 1)
            .contentShape(Rectangle())
            .onHover { inside in hovered = inside ? item.id : nil }
            .help(help)
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
                .updating($drag) { value, state, _ in state = Movement(item: item, point: value.location) }
                .onEnded { finish(Movement(item: item, point: $0.location)) })
            .focusable()
            .focused($focused, equals: item.id)
            .onKeyPress(.return) { bar.transfer(item, hidden: !tray); return .handled }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                guard key.modifiers.contains(.option) else { return .ignored }
                bar.transfer(item, hidden: tray, index: index + (key.key == .leftArrow ? -1 : 1))
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(help)
            .accessibilityHint(tray ? "Move to menu bar" : "Move to extension tray")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { bar.transfer(item, hidden: !tray) }
            .accessibilityActions { actions(item, tray: tray, index: index, count: count) }
            .contextMenu { actions(item, tray: tray, index: index, count: count) }
    }

    /// Advance one item at a time only while dragging against a clipped edge.
    /// Geometry changes trigger the next step. No timer runs when idle.
    private func scrollTarget(tray: Bool, entries: [Extra]) -> String? {
        guard let point = drag?.point, let viewport = frames[.viewport(tray)],
              viewport.contains(point), let content = frames[.content(tray)] else { return nil }
        let pitch = RowDrop.pitch
        if point.x < viewport.minX + 24, content.minX < viewport.minX - 1 {
            let index = Int(ceil((viewport.minX - content.minX) / pitch)) - 1
            return entries.indices.contains(index) ? entries[index].id : nil
        }
        if point.x > viewport.maxX - 24, content.maxX > viewport.maxX + 1 {
            let index = Int(floor((viewport.maxX - content.minX) / pitch))
            return entries.indices.contains(index) ? entries[index].id : nil
        }
        return nil
    }

    private func lane(tray: Bool) -> some View {
        let entries = tray ? bar.row : bar.otherItems
        let target = drag.flatMap { drop($0, tray: tray, entries: entries) }
        let next = scrollTarget(tray: tray, entries: entries)
        let content = frames[.content(tray)]
        let viewport = frames[.viewport(tray)]
        let edges = ScrollEdges(row: content, viewport: viewport)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text(tray ? "Extension Tray" : "Visible in Menu Bar").font(.headline)
                Text(String(entries.count)).monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                            tile(item, tray: tray, index: index, count: entries.count).id(item.id)
                        }
                    }
                    .frame(minHeight: 40)
                    .background(measure(.content(tray)))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 60)
                .mask { ScrollFade(axis: .horizontal, edges: edges) }
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(alignment: .leading) {
                    if let target, let content, let viewport {
                        let x = content.minX - viewport.minX + CGFloat(target.gap) * RowDrop.pitch
                        Capsule().fill(Color.accentColor).frame(width: 3, height: 32)
                            .offset(x: min(max(x, 5), viewport.width - 5) - 1.5)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    shape.strokeBorder(target == nil ? Color.primary.opacity(0.10) : Color.accentColor,
                                       lineWidth: target == nil ? 1 : 2)
                }
                .overlay {
                    if entries.isEmpty && target == nil {
                        Image(systemName: "plus").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .clipShape(shape)
                .background(measure(.viewport(tray)))
                .task(id: next) {
                    guard let next else { return }
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                    proxy.scrollTo(next)
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            lane(tray: false)
            lane(tray: true)
        }
        .coordinateSpace(name: space)
        .onPreferenceChange(RowBounds.self) { frames = $0 }
        .overlay(alignment: .topLeading) {
            if let drag {
                Badge(item: drag.item, bar: bar, side: 32)
                    .shadow(radius: 4).position(drag.point).allowsHitTesting(false)
            }
        }
        .disabled(bar.moving || bar.folding)
    }
}
