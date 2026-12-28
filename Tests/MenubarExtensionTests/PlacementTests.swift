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
        let region = MenuBarRegion(display: CGRect(x: 0, y: 0, width: 1800, height: 1169),
                                   topRight: CGRect(x: 1010, y: 1131, width: 790, height: 38), thickness: 24)
        XCTAssertFalse(region.contains(CGRect(x: 838, y: 1126, width: 38, height: 43)))
        XCTAssertTrue(region.contains(CGRect(x: 1386, y: 1126, width: 38, height: 43)))
        XCTAssertTrue(region.contains(CGRect(x: 1564, y: 1126, width: 31, height: 43)))
    }

    func testChevronSeparatesRowsAndRequiresAdjacentSpace() {
        let arrow = CGRect(x: 1400, y: 1126, width: 32, height: 43)
        let boundary = MenuBarRegion.boundary(chevron: arrow, top: 1169)
        XCTAssertEqual(boundary.isLeft(CGPoint(x: 1390, y: 22)), true)
        XCTAssertEqual(boundary.isLeft(CGPoint(x: 1442, y: 22)), false)
        let blank = CGRect(x: 1384, y: 1126, width: 16, height: 43)
        XCTAssertTrue(MenuBarRegion.adjacent(spacer: blank, chevron: arrow))
        XCTAssertFalse(MenuBarRegion.adjacent(spacer: blank.offsetBy(dx: -30, dy: 0), chevron: arrow))
        XCTAssertFalse(MenuBarRegion.adjacent(spacer: blank.offsetBy(dx: 0, dy: 50), chevron: arrow))
    }

    func testChevronPreservesOldHiddenBoundaryUnlessReset() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = "NSStatusItem Preferred Position "
        defaults.set(325, forKey: key + "MenubarExtension.Divider")
        defaults.set(24, forKey: key + "Other")
        MenuBarControls.prepare(defaults, dividerOffset: 300)
        XCTAssertEqual(defaults.integer(forKey: key + MenuBarControls.chevron), 325)
        MenuBarControls.prepare(defaults, dividerOffset: 300, reset: true)
        XCTAssertEqual(defaults.integer(forKey: key + MenuBarControls.chevron), 300)
        XCTAssertEqual(defaults.integer(forKey: key + MenuBarControls.spacer), 301)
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

    func testHiddenDropUsesNativeNeighboursOnHiddenSide() {
        let edge = Boundary(divider: CGPoint(x: 100, y: 16), toggle: CGPoint(x: 140, y: 16), tolerance: 8)
        let a = extra("a", x: 30), b = extra("b", x: 80)
        let slot = VisibleSlot(in: [a, b], excluding: "new", index: 1)
        let inserted = extra("new", x: 50)
        XCTAssertTrue(MoveCheck.confirmed(inserted, hidden: true, slot: slot, observed: [a,b], edge: edge))
        XCTAssertFalse(MoveCheck.confirmed(inserted, hidden: true, slot: slot, observed: [b], edge: edge))
        XCTAssertFalse(MoveCheck.confirmed(inserted, hidden: true, slot: slot, observed: [a,extra("b", x: 160)], edge: edge))
        XCTAssertFalse(MoveCheck.confirmed(extra("new", x: 90), hidden: true, slot: slot, observed: [a,b], edge: edge))
    }
}
