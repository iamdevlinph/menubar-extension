import AppKit
import SwiftUI
import BarCore
import XCTest
@testable import MenubarExtension

final class ArtworkTests: XCTestCase {
    func testSystemItemsUseDistinctFallbacksWithoutCapture() async throws {
        try await MainActor.run {
            let owner = Owner(key: "system", pid: 1, name: "Control Center")
            let bar = BarController(login: .preview)
            let images = try ["clock", "controlcenter", "wifi", "battery", "bluetooth", "now-playing"].map { name in
                var item = Extra(id: name, owner: owner, title: name)
                item.statusIdentifier = "com.apple.menuextra." + name
                return try XCTUnwrap(bar.image(for: item)?.tiffRepresentation)
            }
            XCTAssertEqual(Set(images).count, images.count)
        }
    }

    func testMenuBarIconsUseItemIdentityAndKeepLastGoodCapture() async {
        await MainActor.run {
            let owner = Owner(key: "system", pid: 1, name: "System")
            let wifi = Extra(id: "wifi", owner: owner, title: "Wi-Fi")
            let battery = Extra(id: "battery", owner: owner, title: "Battery")
            let size = NSSize(width: 24, height: 24)
            let glyph = NSImage(size: size, flipped: false) { rect in
                NSColor.white.setFill()
                rect.insetBy(dx: 4, dy: 4).fill()
                return true
            }
            let blank = NSImage(size: size, flipped: false) { _ in true }
            let flat = NSImage(size: size, flipped: false) { rect in
                NSColor.gray.setFill()
                rect.fill()
                return true
            }
            var cache = MenuBarArtwork()
            XCTAssertTrue(cache.store(glyph, for: wifi))
            XCTAssertTrue(glyph.isTemplate)
            XCTAssertNil(cache.image(for: battery))
            XCTAssertFalse(cache.store(blank, for: wifi))
            XCTAssertFalse(cache.store(flat, for: wifi))
            var unavailable = wifi
            unavailable.available = false
            cache.retain([unavailable, battery])
            XCTAssertTrue(cache.image(for: wifi) === glyph)
            var restarted = wifi
            restarted.owner = Owner(key: "system", pid: 2, name: "System")
            XCTAssertNil(cache.image(for: restarted))
            cache.retain([restarted])
            XCTAssertNil(cache.image(for: wifi))
        }
    }

    #if DEBUG
    func testUnknownSystemItemUsesItsAppArtwork() async {
        await MainActor.run {
            let owner = Owner(key: "system", pid: 2_000_000, name: "System")
            var item = Extra(id: "extra", owner: owner, title: "New Extra")
            item.statusIdentifier = "com.apple.menuextra.unknown"
            let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
                NSColor.purple.setFill()
                rect.fill()
                return true
            }
            let bar = BarController.preview(items: [item], layout: .init(), icons: [owner: image])
            XCTAssertTrue(bar.image(for: item) === image)
        }
    }
    #endif

    func testTransparentArtworkUsesFallbackAndVisibleArtworkDoesNot() async {
        await MainActor.run {
            let blank = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { _ in true }
            let painted = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
                NSColor.purple.setFill()
                rect.fill()
                return true
            }
            XCTAssertFalse(Artwork.hasPixels(blank))
            XCTAssertTrue(Artwork.hasPixels(painted))
        }
    }
}


extension ArtworkTests {
    func testDropdownFitsOneRowEvenAfterAnUpgrade() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let items = (0..<8).map { i in
                let owner = Owner(key: "sample-\(i)", pid: Int32(2_000_000 + i), name: "Sample")
                return Extra(id: "icon-\(i)", owner: owner, title: "Sample \(i)", center: CGPoint(x: i * 20, y: 10))
            }
            var layout = BarCore.Layout()
            layout.measure(items, at: Boundary(divider: CGPoint(x: 200, y: 10),
                                               toggle: CGPoint(x: 220, y: 10), tolerance: 5))
            let bar = BarController(login: .preview, initialItems: items, initialLayout: layout)
            let original = UserDefaults.standard.object(forKey: "showNames")
            defer { UserDefaults.standard.set(original, forKey: "showNames") }
            UserDefaults.standard.set(true, forKey: "showNames")
            let upgraded = BarController(login: .preview, initialItems: items, initialLayout: layout)
            let compact = NSHostingView(rootView: RowView(bar: bar, maximumWidth: 500)).fittingSize
            XCTAssertEqual(compact.width, 266, accuracy: 2)
            XCTAssertEqual(compact.height, 40, accuracy: 2)
            let saved = NSHostingView(rootView: RowView(bar: upgraded, maximumWidth: 500)).fittingSize
            XCTAssertEqual(saved, compact)
            let crowded = NSHostingView(rootView: RowView(bar: bar, maximumWidth: 150)).fittingSize
            XCTAssertEqual(crowded.width, 150, accuracy: 1)
            XCTAssertEqual(crowded.height, compact.height)
            #if DEBUG
            if let output = ProcessInfo.processInfo.environment["MENUBAR_PREVIEW_DIR"], let screen = NSScreen.main {
                let anchor = CGRect(x: screen.frame.maxX - 32, y: screen.frame.maxY - 24, width: 24, height: 24)
                let symbols = ["headphones", "moon.fill", "battery.75", "wifi", "timer", "camera", "cloud"]
                var icons: [Owner: NSImage] = [:]
                for (item, symbol) in zip(items, symbols) {
                    icons[item.owner] = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                }
                let preview = BarController.preview(items: items, layout: layout, icons: icons)
                let panel = TrayPanel(bar: preview, screen: screen, anchor: anchor)
                panel.present()
                defer { panel.close() }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                XCTAssertFalse(panel.isKeyWindow)
                XCTAssertLessThan(panel.frame.maxX, screen.frame.maxX)
                XCTAssertLessThan(panel.frame.maxY, anchor.minY)
                XCTAssertEqual(panel.frame.height, compact.height)
                try EditorTests.snapshot(try XCTUnwrap(panel.contentView), to: output, name: "Tray")
            }
            #endif
        }
    }
}
