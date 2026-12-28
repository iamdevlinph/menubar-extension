import AppKit
import SwiftUI
import BarCore

enum Artwork {
    static func systemFallback(_ identifier: String) -> NSImage? {
        let symbol: String
        switch identifier {
        case "com.apple.menuextra.clock": symbol = "clock"
        case "com.apple.menuextra.controlcenter": symbol = "switch.2"
        case "com.apple.menuextra.wifi": symbol = "wifi"
        case "com.apple.menuextra.battery": symbol = "battery.50"
        case "com.apple.menuextra.bluetooth": symbol = "antenna.radiowaves.left.and.right"
        case "com.apple.menuextra.now-playing": symbol = "play.circle"
        case "com.apple.menuextra.volume": symbol = "speaker.wave.2"
        case "com.apple.menuextra.focusmode": symbol = "moon"
        default: return nil
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    /// A valid NSImage may still be fully transparent.
    static func hasPixels(_ image: NSImage) -> Bool {
        rendering(for: image) != nil
    }

    static func rendering(for image: NSImage) -> Image.TemplateRenderingMode? {
        guard image.isValid, image.size.width > 0, image.size.height > 0,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: 16, height: 16))
        context.draw(source, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        var visible = false
        var transparent = false
        for i in stride(from: 0, to: 1024, by: 4) {
            guard bytes[i + 3] > 24 else { transparent = true; continue }
            visible = true
            let (r, g, b) = (bytes[i], bytes[i + 1], bytes[i + 2])
            if max(r, g, b) - min(r, g, b) > 12 { return .original }
        }
        // White menu bar glyphs must remain visible against a light editor.
        return visible ? (transparent ? .template : .original) : nil
    }
}

@MainActor
struct Badge: View {
    let item: Extra
    let bar: BarController
    var side: CGFloat = 32
    var width: CGFloat?

    var body: some View {
        Group {
            if let icon = bar.image(for: item) {
                Image(nsImage: icon).renderingMode(icon.isTemplate ? .template : .original)
                    .resizable().interpolation(.high).scaledToFit()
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
        .frame(width: width ?? side, height: side)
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

extension Extra {
    var help: String {
        [title, detail, available ? "" : "Temporarily unavailable"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A contextual click should open the original menu directly, without a second menu.
private struct SecondaryClick: NSViewRepresentable {
    var action: () -> Void

    final class Target: NSView {
        var action: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let type = NSApp.currentEvent?.type, type == .rightMouseDown || type == .rightMouseUp else { return nil }
            return super.hitTest(point)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func rightMouseDown(with event: NSEvent) {}
        override func rightMouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
        }
    }

    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.action = action }
}

@MainActor
struct RowView: View {
    @ObservedObject var bar: BarController
    var maximumWidth: CGFloat
    var keyboard = false
    var resize: (CGSize) -> Void = { _ in }
    @State private var hovered: String?
    @FocusState private var focused: String?
    @Namespace private var viewport
    @State private var edges = ScrollEdges()

    private let iconHeight: CGFloat = 22
    private let padding: CGFloat = 5

    private func width(for item: Extra) -> CGFloat {
        guard let size = bar.image(for: item)?.size, size.height > 0 else { return iconHeight }
        return max(iconHeight, iconHeight * size.width / size.height)
    }

    var body: some View {
        let entries = bar.row
        let space = viewport
        Group {
            if entries.isEmpty {
                Button(bar.scanning ? "Looking for icons…" : "No hidden icons · Edit Layout…") { bar.arrange() }
                    .buttonStyle(.plain).padding(.horizontal, 10).frame(height: 30)
            } else {
                let width = min(maximumWidth - 2 * padding, entries.reduce(0) { $0 + self.width(for: $1) + 10 })
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(entries) { item in
                            Button {
                                bar.open(item, contextMenu: NSApp.currentEvent?.modifierFlags.contains(.control) == true)
                            } label: {
                                Badge(item: item, bar: bar, side: iconHeight, width: self.width(for: item))
                                    .padding(.horizontal, 5).frame(height: 30).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(hovered == item.id ? Color.primary.opacity(0.12) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .overlay { SecondaryClick { bar.open(item, contextMenu: true) }.accessibilityHidden(true) }
                            .onHover { inside in hovered = inside ? item.id : nil }
                            .accessibilityLabel(item.help)
                            .accessibilityAction(named: "Open Context Menu") { bar.open(item, contextMenu: true) }
                            .help(item.help)
                            .focused($focused, equals: item.id)
                            .overlay {
                                if focused == item.id {
                                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                            }
                            .onKeyPress(keys: [.leftArrow, .rightArrow, .return]) { key in
                                if key.key == .return {
                                    bar.open(item, contextMenu: key.modifiers.contains(.control))
                                } else if let i = entries.firstIndex(where: { $0.id == item.id }) {
                                    let next = i + (key.key == .leftArrow ? -1 : 1)
                                    if entries.indices.contains(next) { focused = entries[next].id }
                                }
                                return .handled
                            }
                        }
                    }
                    .onGeometryChange(for: ScrollEdges.self) { proxy in
                        let frame = proxy.frame(in: .named(space))
                        return ScrollEdges(offset: frame.minX, length: frame.width, viewport: width)
                    } action: { edges = $0 }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: width, height: 30)
                .coordinateSpace(name: space)
                .mask { ScrollFade(edges: edges) }
                .onAppear { if keyboard { focused = entries.first?.id } }
            }
        }
        .padding(padding).fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.13)).allowsHitTesting(false) }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resize($0) }
    }
}
