import AppKit
import SwiftUI
import BarCore
import XCTest
@testable import MenubarExtension

final class ArtworkTests: XCTestCase {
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
            var cache = MenuBarArtwork()
            XCTAssertTrue(cache.store(glyph, for: wifi))
            XCTAssertTrue(glyph.isTemplate)
            XCTAssertNil(cache.image(for: battery))
            XCTAssertFalse(cache.store(blank, for: wifi))
            XCTAssertTrue(cache.image(for: wifi) === glyph)
            var restarted = wifi
            restarted.owner = Owner(key: "system", pid: 2, name: "System")
            XCTAssertNil(cache.image(for: restarted))
            cache.retain([restarted])
            XCTAssertNil(cache.image(for: wifi))
        }
    }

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
    func testNativeTrayUsesCompactIconRowsEvenAfterAnUpgrade() async {
        await MainActor.run {
            _ = NSApplication.shared
            let owner = Owner(key: "sample", pid: 2_000_000, name: "Sample")
            let items = (0..<8).map {
                Extra(id: "icon-\($0)", owner: owner, title: "Sample \($0)", center: CGPoint(x: $0 * 20, y: 10))
            }
            var layout = BarCore.Layout()
            layout.measure(items, at: Boundary(divider: CGPoint(x: 200, y: 10),
                                               toggle: CGPoint(x: 220, y: 10), tolerance: 5))
            let bar = BarController(login: .preview, initialItems: items, initialLayout: layout)
            let original = UserDefaults.standard.object(forKey: "showNames")
            defer { UserDefaults.standard.set(original, forKey: "showNames") }
            UserDefaults.standard.set(true, forKey: "showNames")
            let upgraded = BarController(login: .preview, initialItems: items, initialLayout: layout)
            let compact = NSHostingView(rootView: RowView(bar: bar)).fittingSize
            XCTAssertEqual(compact.width, 220, accuracy: 2)
            XCTAssertEqual(compact.height, 116, accuracy: 2)
            let saved = NSHostingView(rootView: RowView(bar: upgraded)).fittingSize
            XCTAssertEqual(saved, compact)
        }
    }
}
