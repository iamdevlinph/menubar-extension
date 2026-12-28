import AppKit
import SwiftUI
import BarCore

enum Artwork {
    /// A valid NSImage may still be fully transparent. Check a tiny copy of the
    /// application artwork in memory. No screen or window pixels are requested.
    static func hasPixels(_ image: NSImage) -> Bool {
        guard image.isValid, image.size.width > 0, image.size.height > 0,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        context.clear(CGRect(x: 0, y: 0, width: 16, height: 16))
        context.draw(source, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        return stride(from: 3, to: 1024, by: 4).contains { bytes[$0] > 24 }
    }
}

@MainActor
struct Badge: View {
    let item: Extra
    let bar: BarController
    var side: CGFloat = 32

    var body: some View {
        Group {
            if let icon = bar.image(for: item.owner) {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
                    .fill(Color.indigo.gradient)
                    .overlay {
                        Text(String(item.title.prefix(1)).uppercased())
                            .font(.system(size: side * 0.51, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: side, height: side)
        .overlay(alignment: .bottomTrailing) {
            if !item.available {
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette).foregroundStyle(.black, .yellow)
                    .font(.system(size: 13)).offset(x: 2, y: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

@MainActor
struct RowView: View {
    @ObservedObject var bar: BarController

    var body: some View {
        VStack(spacing: 8) {
            if bar.row.isEmpty {
                VStack(spacing: 9) {
                    Text(bar.scanning ? "Looking for icons…" : "No hidden icons").font(.headline)
                    Button("Arrange Icons…") { bar.arrange() }
                }.frame(width: 196, height: 78)
            } else {
                IconBoard(bar: bar, editing: false)
            }
            if let text = bar.warning {
                Text(text).font(.caption).foregroundStyle(.secondary)
                    .frame(width: 205).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9).fixedSize()
    }
}

private enum Cell: Hashable {
    case item(String)
    case lane(Bool)
}

private struct Bounds: PreferenceKey {
    static let defaultValue: [Cell: CGRect] = [:]
    static func reduce(value: inout [Cell: CGRect], nextValue: () -> [Cell: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct Movement {
    let item: Extra
    var pointer: CGPoint
}

/// Both windows use the same grid, identity and persisted order. Dragging
/// holds the source slot open. Only a completed drop changes the layout.
@MainActor
struct IconBoard: View {
    @ObservedObject var bar: BarController
    let editing: Bool
    @Namespace private var space
    @State private var frames: [Cell: CGRect] = [:]
    @GestureState private var drag: Movement?
    @State private var hovered: String?
    @FocusState private var focused: String?

    private var labels: Bool { editing || bar.names }
    private var cellWidth: CGFloat { labels ? 84 : 49 }
    private var cellHeight: CGFloat { labels ? 74 : 48 }
    private var columns: Int { editing ? 5 : min(max(1, bar.row.count), 4) }

    private func measure(_ key: Cell) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: Bounds.self, value: [key: proxy.frame(in: .named(space))])
        }
    }

    private func destination(_ point: CGPoint) -> (tray: Bool, index: Int?)? {
        for hidden in [true, false] {
            guard frames[.lane(hidden)]?.contains(point) == true else { continue }
            let entries = hidden ? bar.row : bar.otherItems
            let index = entries.firstIndex { frames[.item($0.id)]?.insetBy(dx: -1, dy: -1).contains(point) == true }
            return (hidden, index)
        }
        return nil
    }

    private func drop(_ item: Extra, at point: CGPoint) {
        let wasHidden = bar.layout.inRow(item.id)
        if let target = destination(point) {
            if target.tray != wasHidden {
                bar.transfer(item, hidden: target.tray, index: target.index)
            } else if wasHidden {
                bar.move(item, to: target.index ?? max(0, bar.row.count - 1))
            }
        } else if wasHidden {
            let mouse = NSEvent.mouseLocation
            if NSScreen.screens.contains(where: {
                $0.frame.contains(mouse) && mouse.y >= $0.frame.maxY - NSStatusBar.system.thickness
            }) { bar.transfer(item, hidden: false) }
        }
    }

    private func tap(_ item: Extra) {
        if editing { bar.transfer(item, hidden: !bar.layout.inRow(item.id)) }
        else { bar.open(item, contextMenu: NSEvent.modifierFlags.contains(.option)) }
    }

    @ViewBuilder private func actions(_ item: Extra) -> some View {
        Button("Open Menu") { bar.open(item) }
        Button("Open Context Menu") { bar.open(item, contextMenu: true) }
        Divider()
        if let i = bar.row.firstIndex(where: { $0.id == item.id }) {
            Button("Show in Menu Bar") { bar.transfer(item, hidden: false) }
            Button("Move Earlier") { bar.move(item, to: i - 1) }.disabled(i == 0)
            Button("Move Later") { bar.move(item, to: i + 1) }.disabled(i + 1 == bar.row.count)
        } else {
            Button("Move to Extension") { bar.transfer(item, hidden: true) }
        }
        if !item.available { Button("Forget Unavailable Icon") { bar.forget(item) } }
        if !editing { Button("Arrange Icons…") { bar.arrange() } }
    }

    private func tile(_ item: Extra, hidden: Bool, index: Int) -> some View {
        let target = drag.flatMap { destination($0.pointer) }
        let mark = target?.tray == hidden && target?.index == index && drag?.item.id != item.id
        let earlier = drag.flatMap { d in bar.row.firstIndex { $0.id == d.item.id } } ?? index
        let help = [item.title, item.detail, item.available ? "" : "Temporarily unavailable. Click to retry."]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(spacing: 4) {
            Badge(item: item, bar: bar)
            if labels {
                Text(item.title).font(.system(size: 11, weight: .medium))
                    .lineLimit(2, reservesSpace: true).truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 3).frame(width: cellWidth, height: cellHeight)
        .background(hovered == item.id ? Color.accentColor.opacity(0.15) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9))
        .opacity(drag?.item.id == item.id ? 0.28 : 1)
        .background(measure(.item(item.id)))
        .overlay(alignment: earlier < index ? .trailing : .leading) {
            if mark { Capsule().fill(Color.accentColor).frame(width: 3, height: 36) }
        }
        .contentShape(Rectangle())
        .onHover { inside in hovered = inside ? item.id : nil }
        .help(help)
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
            .updating($drag) { value, state, _ in state = Movement(item: item, pointer: value.location) }
            .onEnded { drop(item, at: $0.location) }
            .exclusively(before: TapGesture().onEnded { tap(item) }))
        .focusable()
        .focused($focused, equals: item.id)
        .onKeyPress(.return) { tap(item); return .handled }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard hidden, key.modifiers.contains(.option) else { return .ignored }
            bar.move(item, to: index + (key.key == .leftArrow ? -1 : 1))
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(item) }
        .accessibilityActions { actions(item) }
        .contextMenu { actions(item) }
    }

    @ViewBuilder private func lane(hidden: Bool) -> some View {
        let entries = hidden ? bar.row : bar.otherItems
        let hot = drag.map { destination($0.pointer)?.tray == hidden } ?? false
        VStack(alignment: .leading, spacing: 6) {
            if editing {
                HStack {
                    Text(hidden ? "Extension tray" : "Visible in menu bar").font(.headline)
                    Text(String(entries.count)).foregroundStyle(.secondary)
                }
            }
            Group {
                if entries.isEmpty {
                    Text("Drop an icon here").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 66)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellWidth), spacing: 2),
                                            count: columns), spacing: 2) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                            tile(item, hidden: hidden, index: index)
                        }
                    }
                }
            }
            .padding(editing ? 7 : 0)
            .background(editing ? Color(nsColor: .controlBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay { if hot && editing { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor) } }
            .background(measure(.lane(hidden)))
        }
    }

    var body: some View {
        let rows = CGFloat((bar.row.count + columns - 1) / columns)
        let height = max(cellHeight, rows * (cellHeight + 2) - 2)
        let width = CGFloat(columns) * (cellWidth + 2) - 2
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                if editing { lane(hidden: false) }
                lane(hidden: true)
            }
            .padding(.horizontal, editing ? 4 : 0)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: editing ? nil : width, height: editing ? nil : min(380, height))
        .coordinateSpace(name: space)
        .onPreferenceChange(Bounds.self) { frames = $0 }
        .overlay(alignment: .topLeading) {
            if let drag {
                Badge(item: drag.item, bar: bar, side: 36).shadow(radius: 4)
                    .position(drag.pointer).allowsHitTesting(false)
            }
        }
        .disabled(bar.moving || bar.folding)
    }
}
