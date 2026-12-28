import AppKit
import BarCore
import XCTest
@testable import MenubarExtension

final class PlacementTests: XCTestCase {
    private let macbook = MenuBarRegion(
        display: CGRect(x: 0, y: 0, width: 1512, height: 982),
        topRight: CGRect(x: 842, y: 950, width: 670, height: 32), thickness: 24
    )
    private let owner = Owner(key: "unit.app", pid: 1234, name: "Sample")
    private func extra(_ id: String, x: CGFloat) -> Extra {
        Extra(id: id, owner: owner, title: nil, center: CGPoint(x: x, y: 16))
    }

    func testNotchAndUnavailableControls() {
        XCTAssertFalse(macbook.contains(CGRect(x: 796, y: 950, width: 22, height: 32)))
        XCTAssertFalse(macbook.contains(CGRect(x: 835, y: 950, width: 22, height: 32)))
        XCTAssertFalse(macbook.contains(CGRect(x: 1090, y: 878, width: 22, height: 32)))
        XCTAssertTrue(macbook.contains(CGRect(x: 1090, y: 950, width: 22, height: 32)))
        XCTAssertLessThan(CGFloat(macbook.dividerOffset), macbook.strip.width)
    }

    func testMarkerIsAVisibleTemplate() async {
        await MainActor.run {
            let image = MenuBarControls.marker()
            XCTAssertTrue(image.isTemplate)
            XCTAssertTrue(Artwork.hasPixels(image))
        }
    }

    func testRestoreWritesOnlyOurTwoPositionHintsAndPreservesCustomPositionsOnLaunch() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = "NSStatusItem Preferred Position "
        defaults.set(785, forKey: key + MenuBarControls.arrow)
        defaults.set(24, forKey: key + "Other")
        MenuBarControls.prepare(defaults, dividerOffset: 325)
        XCTAssertEqual(defaults.integer(forKey: key + MenuBarControls.arrow), 785)
        XCTAssertEqual(defaults.integer(forKey: key + MenuBarControls.divider), 325)
        MenuBarControls.prepare(defaults, dividerOffset: 1, reset: true)
        XCTAssertEqual(defaults.object(forKey: key + MenuBarControls.arrow) as? Int, 0)
        XCTAssertEqual(defaults.integer(forKey: key + MenuBarControls.divider), 1)
        XCTAssertEqual(defaults.integer(forKey: key + "Other"), 24)
    }

    func testStatusWindowRequiresAnUnambiguousOwnerAndCenter() {
        let icon = extra("one", x: 35)
        let rect = CGRect(x: 23, y: 0, width: 24, height: 32)
        let window = StatusWindow(id: 1, pid: owner.pid, rect: rect, hosted: false)
        let other = StatusWindow(id: 2, pid: 235, rect: rect, hosted: false)
        let hosted = StatusWindow(id: 3, pid: 236, rect: rect, hosted: true)
        XCTAssertEqual(StatusWindow.match(icon, in: [window]), window)
        XCTAssertEqual(StatusWindow.match(icon, in: [hosted]), hosted)
        XCTAssertNil(StatusWindow.match(icon, in: [other]))
        XCTAssertNil(StatusWindow.match(icon, in: [window, hosted]))
        XCTAssertNil(StatusWindow.match(extra("two", x: 24), in: [window]))
        var missing = icon
        missing.available = false
        XCTAssertNil(StatusWindow.match(missing, in: [window]))
    }

    func testMoveRequiresMeasuredDestinationAndStopsAfterFiveAttempts() {
        let edge = Boundary(divider: CGPoint(x: 100, y: 16), toggle: CGPoint(x: 140, y: 16), tolerance: 8)
        let visible = extra("a", x: 180)
        let hidden = extra("a", x: 70)
        var attempts = MoveCheck()
        for _ in 0..<5 {
            XCTAssertTrue(attempts.beginAttempt())
            XCTAssertFalse(MoveCheck.confirmed(visible, hidden: true, slot: nil, observed: [visible], edge: edge))
            XCTAssertTrue(MoveCheck.confirmed(hidden, hidden: true, slot: nil, observed: [hidden], edge: edge))
        }
        XCTAssertFalse(attempts.beginAttempt())
        let slot = VisibleSlot(in: [extra("b", x: 150)], excluding: "a", index: 0)
        XCTAssertFalse(MoveCheck.confirmed(visible, hidden: false, slot: slot, observed: slot.neighbours, edge: edge))
        XCTAssertTrue(MoveCheck.confirmed(extra("a", x: 130), hidden: false, slot: slot, observed: slot.neighbours, edge: edge))
    }
}
