import AppKit
import SwiftUI
import BarCore

enum Artwork {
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

extension Extra {
    var help: String {
        [title, detail, available ? "" : "Temporarily unavailable"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The popup only opens menus. All changes to a layout start in the editor.
@MainActor
struct RowView: View {
    @ObservedObject var bar: BarController
    @State private var hovered: String?
    @Namespace private var viewport
    @State private var edges = ScrollEdges()

    var body: some View {
        let entries = bar.row
        let space = viewport
        VStack(spacing: 8) {
            if entries.isEmpty {
                VStack(spacing: 9) {
                    Text(bar.scanning ? "Looking for icons…" : "Your tray is empty").font(.headline)
                    Button("Menu Bar Layout…") { bar.arrange() }
                }.frame(width: 214, height: 82)
            } else {
                let columns = min(entries.count, 4)
                let rows = (entries.count + columns - 1) / columns
                let height = min(380, CGFloat(rows * 50 - 2))
                ScrollView(.vertical) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(49), spacing: 2), count: columns), spacing: 2) {
                        ForEach(entries) { item in
                            Button { bar.open(item) } label: {
                                Badge(item: item, bar: bar)
                                    .frame(width: 49, height: 48).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(hovered == item.id ? Color.accentColor.opacity(0.15) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 9))
                            .onHover { inside in hovered = inside ? item.id : nil }
                            .accessibilityLabel(item.help)
                            .help(item.help)
                            .contextMenu {
                                Button("Open Menu") { bar.open(item) }
                                Button("Open Context Menu") { bar.open(item, contextMenu: true) }
                                Divider()
                                Button("Menu Bar Layout…") { bar.arrange() }
                            }
                        }
                    }
                    .onGeometryChange(for: ScrollEdges.self) { proxy in
                        let frame = proxy.frame(in: .named(space))
                        return ScrollEdges(offset: frame.minY, length: frame.height, viewport: height)
                    } action: { edges = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: CGFloat(columns * 51 - 2), height: height)
                .coordinateSpace(name: space)
                .mask { ScrollFade(axis: .vertical, edges: edges) }
            }
            if let text = bar.warning {
                Text(text).font(.caption).foregroundStyle(.secondary)
                    .frame(width: 205).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9).fixedSize()
    }
}
