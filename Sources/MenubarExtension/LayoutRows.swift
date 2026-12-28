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

@MainActor
struct LayoutRows: View {
    @ObservedObject var bar: BarController
    @State private var hovered: String?
    @FocusState private var focused: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder private func actions(_ item: Extra, tray: Bool, index: Int, count: Int) -> some View {
        Button(tray ? "Show in Menu Bar" : "Move to Hidden") { bar.transfer(item, hidden: !tray) }
        Button("Move Left") { bar.transfer(item, hidden: tray, index: index - 1) }.disabled(index == 0)
        Button("Move Right") { bar.transfer(item, hidden: tray, index: index + 1) }.disabled(index + 1 >= count)
        if !item.available { Button("Forget Unavailable Icon") { bar.forget(item) } }
    }

    private func tile(_ item: Extra, tray: Bool, index: Int, count: Int) -> some View {
        let help = item.help
        return Badge(item: item, bar: bar, side: 28)
            .frame(width: RowDrop.pitch, height: 40)
            .background(hovered == item.id ? Color.accentColor.opacity(0.14) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onHover { inside in hovered = inside ? item.id : nil }
            .help(help)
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
            .accessibilityHint(tray ? "Move to menu bar" : "Move to Hidden")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { bar.transfer(item, hidden: !tray) }
            .accessibilityActions { actions(item, tray: tray, index: index, count: count) }
            .contextMenu { actions(item, tray: tray, index: index, count: count) }
    }

    private func lane(tray: Bool) -> some View {
        let entries = tray ? bar.row : bar.otherItems
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text(tray ? "Hidden" : "Visible").font(.headline)
                Text(String(entries.count)).monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            EditorLane(entries: entries, enabled: !bar.moving && !bar.folding, focus: { focused = $0 },
                       move: { bar.transfer($0, hidden: tray, index: $1) }) { source, gap in
                HStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                        tile(item, tray: tray, index: index, count: entries.count)
                            .opacity(item.id == source ? 0.25 : 1)
                            .offset(x: gap.map { index < $0 ? -4 : 4 } ?? 0)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: gap)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: entries.map(\.id))
            }
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            lane(tray: false)
            lane(tray: true)
        }
        .disabled(bar.moving || bar.folding)
    }
}
