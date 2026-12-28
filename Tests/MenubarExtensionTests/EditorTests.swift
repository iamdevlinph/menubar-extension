import AppKit
import BarCore
import XCTest
@testable import MenubarExtension

final class EditorTests: XCTestCase {
    private let viewport = CGRect(x: 20, y: 60, width: 270, height: 60)

    @MainActor
    func testRestoresHiddenGroupAfterLateAccessibilityGrant() {
        var layout = BarCore.Layout()
        layout.folded = true
        let bar = BarController(login: .preview, initialLayout: layout)
        bar.reconcileAccess(false)
        XCTAssertFalse(bar.folding)
        XCTAssertTrue(bar.layout.folded)
        bar.reconcileAccess(true)
        XCTAssertTrue(bar.folding)
        bar.reconcileAccess(false)
        XCTAssertFalse(bar.folding)
        bar.reconcileAccess(true)
        XCTAssertTrue(bar.folding)

        let revealed = BarController(login: .preview)
        revealed.reconcileAccess(false)
        revealed.reconcileAccess(true)
        XCTAssertFalse(revealed.folding)
    }

    func testRowFadesFollowHiddenIconsAndResizing() {
        func edges(_ x: CGFloat, _ width: CGFloat = 480) -> ScrollEdges {
            ScrollEdges(row: CGRect(x: x, y: 70, width: width, height: 40), viewport: viewport)
        }
        XCTAssertFalse(edges(30).start)
        XCTAssertTrue(edges(30).end)
        XCTAssertTrue(edges(-90).start)
        XCTAssertTrue(edges(-90).end)
        XCTAssertTrue(edges(-200).start)
        XCTAssertFalse(edges(-200).end)
        XCTAssertEqual(edges(30, 240), ScrollEdges())
        XCTAssertEqual(edges(20, 270), ScrollEdges())
        XCTAssertEqual(edges(19.8, 270.4), ScrollEdges())
        XCTAssertEqual(ScrollEdges(row: nil, viewport: viewport), ScrollEdges())
        XCTAssertEqual(ScrollEdges(row: viewport, viewport: nil), ScrollEdges())
    }

    func testNativeDragRoutesOnlyLocalDropsToTheMeasuredSlot() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 200),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let owner = Owner(key: "sample", pid: 1, name: "Sample")
            let items = (0..<12).map { Extra(id: String($0), owner: owner, title: nil) }
            let visible = EditorScroll(frame: CGRect(x: 20, y: 120, width: 310, height: 60))
            let hidden = EditorScroll(frame: CGRect(x: 20, y: 20, width: 310, height: 60))
            window.contentView?.addSubview(visible)
            window.contentView?.addSubview(hidden)
            visible.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 60))
            hidden.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 60))
            visible.entries = items
            visible.contentView.scroll(to: CGPoint(x: 80, y: 0))
            let start = NSPoint(x: 50, y: 150)
            let item = try XCTUnwrap(visible.item(at: start))
            XCTAssertEqual(item.id, "2")
            var received: [(String, Int)] = []
            hidden.move = { received.append(($0.id, $1)) }
            visible.move = hidden.move
            let end = NSPoint(x: 305, y: 50)
            XCTAssertTrue(hidden.performDrop(item, from: visible, at: end))
            XCTAssertEqual(received.first?.0, item.id)
            XCTAssertEqual(received.first?.1, 0)
            XCTAssertTrue(visible.performDrop(item, from: visible, at: NSPoint(x: 166, y: 150)))
            XCTAssertEqual(received.last?.1, 4)
            XCTAssertFalse(hidden.performDrop(item, from: visible, at: start))
            visible.entries.removeAll()
            XCTAssertFalse(hidden.performDrop(item, from: visible, at: end))
            XCTAssertEqual(received.count, 2)
        }
    }

    func testEmptyRowAndDropsOutsideTheEditor() {
        let drop = RowDrop(at: CGPoint(x: 281, y: 88), viewport: viewport, contentX: 30, count: 0, source: nil)
        XCTAssertEqual(drop?.gap, 0)
        XCTAssertEqual(drop?.index, 0)
        for point in [CGPoint(x: 40, y: 20), CGPoint(x: 19, y: 85), CGPoint(x: 291, y: 85), CGPoint(x: 41, y: 121)] {
            XCTAssertNil(RowDrop(at: point, viewport: viewport, contentX: 30, count: 4, source: 1))
        }
    }

    func testInsertionOnEitherSideAndAfterScrolling() {
        func drop(_ x: CGFloat, _ source: Int? = nil, offset: CGFloat = 0, count: Int = 4) -> RowDrop? {
            RowDrop(at: CGPoint(x: x, y: 88), viewport: viewport, contentX: 30 - offset, count: count, source: source)
        }
        XCTAssertEqual(drop(21)?.index, 0)
        XCTAssertEqual(drop(49)?.index, 0)
        XCTAssertEqual(drop(51)?.index, 1)
        XCTAssertEqual(drop(285)?.index, 4)
        XCTAssertEqual(drop(285, 1)?.index, 3)
        XCTAssertEqual(drop(51, 2)?.index, 1)
        XCTAssertEqual(drop(91, 1)?.index, 1)
        XCTAssertEqual(drop(53, offset: 600, count: 28)?.index, 16)
        XCTAssertEqual(drop(53, 7, offset: 600, count: 28)?.index, 15)
    }

    func testVisiblePositionsRequireLiveNeighboursOnTheCorrectSide() {
        let boundary = Boundary(divider: CGPoint(x: 60, y: 12), toggle: CGPoint(x: 80, y: 12), tolerance: 8)
        let owner = Owner(key: "org.sample", pid: 444, name: "Example")
        func extra(_ id: String, _ x: CGFloat) -> Extra {
            Extra(id: id, owner: owner, title: nil, center: CGPoint(x: x, y: 12))
        }
        let icons = [extra("a", 120), extra("b", 160), extra("c", 200)]
        let slot = VisibleSlot(in: icons, excluding: "a", index: 1)
        XCTAssertEqual(slot.neighbours.map(\.id), ["b", "c"])
        XCTAssertFalse(slot.contains(icons[0], in: icons, at: boundary))
        XCTAssertTrue(slot.contains(extra("a", 180), in: icons, at: boundary))
        XCTAssertFalse(slot.contains(extra("a", 180), in: Array(icons.prefix(2)), at: boundary))
        XCTAssertFalse(slot.contains(extra("a", 220), in: icons, at: boundary))
        XCTAssertFalse(slot.contains(extra("a", 30), in: icons, at: boundary))
        XCTAssertEqual(VisibleSlot(in: icons, excluding: "c", index: 0).right?.id, "a")
        XCTAssertEqual(VisibleSlot(in: icons, excluding: "d", index: 3).left?.id, "c")
    }

    #if DEBUG
    func testEditorResizesAndRetainsBothGroups() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let samples = ["Music", "Notes", "Mail", "Messages", "Maps", "Books", "Podcasts", "Photos",
                           "Preview", "Reminders", "Calculator", "Shortcuts", "FaceTime", "Safari", "Calendar",
                           "Contacts", "Home", "News", "Weather", "Freeform", "TV", "VoiceMemos", "Clock",
                           "Dictionary", "TextEdit", "QuickTime Player", "Font Book", "Stocks", "FindMy"]
            let items = samples.enumerated().map { index, name -> Extra in
                let owner = Owner(key: "sample.\(index)", pid: Int32(2_000_000 + index), name: name)
                return Extra(id: owner.key, owner: owner, title: name, center: CGPoint(x: 10 + 24 * index, y: 12))
            }
            var layout = BarCore.Layout()
            layout.measure(items, at: Boundary(divider: CGPoint(x: 218, y: 12),
                                               toggle: CGPoint(x: 230, y: 12), tolerance: 8))
            let output = ProcessInfo.processInfo.environment["MENUBAR_PREVIEW_DIR"]
            var icons: [Owner: NSImage] = [:]
            if output != nil {
                print("Preparing sample artwork")
                for item in items { icons[item.owner] = Self.artwork(item.title) }
            }
            print("Creating editor window")
            let bar = BarController.preview(items: items, layout: layout, icons: icons)
            let window = bar.makeEditorWindow()
            defer { window.close() }
            XCTAssertTrue(window.styleMask.contains(.resizable))
            XCTAssertEqual(bar.row.count, 9)
            XCTAssertEqual(bar.otherItems.count, 20)
            let content = try XCTUnwrap(window.contentView)
            for (width, name, appearance) in [(920, "Editor", NSAppearance.Name.darkAqua),
                                               (560, "Compact", NSAppearance.Name.aqua)] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(NSSize(width: width, height: 354))
                window.center()
                content.layoutSubtreeIfNeeded()
                XCTAssertEqual(content.bounds.width, CGFloat(width), accuracy: 1)
                XCTAssertEqual(content.bounds.height, 354, accuracy: 1)
                if let output {
                    print("Drawing \(name) window")
                    window.orderFrontRegardless()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                    window.displayIfNeeded()
                    try Self.snapshot(content, to: output, name: name + "-content")
                    try Self.snapshot(content.superview ?? content, to: output, name: name)
                    print("Saved \(name) window")
                }
            }
        }
    }

    /// Look up bundled artwork directly so a sample never needs to wait
    /// for Launch Services to resolve a missing app on a headless runner.
    @MainActor private static func artwork(_ name: String) -> NSImage? {
        let base = name == "Safari" ? "/Applications" : "/System/Applications"
        guard let app = Bundle(path: "\(base)/\(name).app") else { return nil }
        var names = ["AppIcon", name, "Application", "app"]
        if let icon = app.object(forInfoDictionaryKey: "CFBundleIconFile") as? String {
            names.insert((icon as NSString).deletingPathExtension, at: 0)
        }
        for asset in names {
            if let url = app.url(forResource: asset, withExtension: "icns"),
               let icon = NSImage(contentsOf: url), Artwork.hasPixels(icon) { return icon }
        }
        return nil
    }

    /// Only draw the view created above. Never read a display or another window.
    @MainActor static func snapshot(_ view: NSView, to directory: String, name: String) throws {
        view.layoutSubtreeIfNeeded()
        let rect = view.bounds
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name + ".png")
        try data.write(to: url)
    }
    #endif
}
