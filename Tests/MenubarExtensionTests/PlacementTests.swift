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
        XCTAssertNil(macbook.statusFrame(at: CGPoint(x: 810, y: 16), primaryTop: 982))
        XCTAssertNotNil(macbook.statusFrame(at: CGPoint(x: 900, y: 16), primaryTop: 982))
        XCTAssertLessThan(CGFloat(macbook.dividerOffset), macbook.strip.width)
    }

    func testDropRequiresPullingDownAndStayingOnTheDisplay() {
        XCTAssertFalse(macbook.acceptsDrop(CGPoint(x: 987, y: 962)))
        XCTAssertFalse(macbook.acceptsDrop(CGPoint(x: 987, y: 948)))
        XCTAssertTrue(macbook.acceptsDrop(CGPoint(x: 987, y: 920)))
        XCTAssertFalse(macbook.acceptsDrop(CGPoint(x: -12, y: 911)))
        let external = MenuBarRegion(display: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
                                     topRight: nil, thickness: 24)
        XCTAssertTrue(external.acceptsDrop(CGPoint(x: -1100, y: 999)))
        XCTAssertFalse(external.acceptsDrop(CGPoint(x: -1100, y: 1060)))
        XCTAssertNotNil(external.statusFrame(at: CGPoint(x: -600, y: -86), primaryTop: 982))
    }

    func testOnlyOptionAloneActivatesDrag() async {
        await MainActor.run {
            XCTAssertTrue(OptionDrag.requested(.option))
            XCTAssertTrue(OptionDrag.requested([.option, .capsLock]))
            for flags: NSEvent.ModifierFlags in [[], .command, [.option, .command], [.control, .option], [.option, .shift]] {
                XCTAssertFalse(OptionDrag.requested(flags))
            }
        }
    }

    func testMarkerIsAVisibleTemplate() async {
        await MainActor.run {
            let image = MenuBarControls.marker()
            XCTAssertTrue(image.isTemplate)
            XCTAssertTrue(Artwork.hasPixels(image))
        }
    }

    func testPullDownAndCancellationDoNotTriggerAnUnintendedClick() async {
        let region = macbook
        let start = CGPoint(x: 956, y: 964)
        let down = CGPoint(x: 960, y: 824)
        await MainActor.run {
            XCTAssertEqual(OptionDrag.result(in: region, start: start, end: down,
                                             dragged: true, modifiers: .option), .add)
            XCTAssertEqual(OptionDrag.result(in: region, start: start, end: down,
                                             dragged: true, modifiers: []), .cancel)
            XCTAssertEqual(OptionDrag.result(in: region, start: start, end: start,
                                             dragged: true, modifiers: .option), .cancel)
            XCTAssertEqual(OptionDrag.result(in: region, start: start, end: start,
                                             dragged: false, modifiers: .option), .click)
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

    func testUpgradeShortcutPersistenceAndManualMove() throws {
        let v1 = Data(#"{"folded":false,"hidden":[],"order":[],"owners":{}}"#.utf8)
        var layout = try JSONDecoder().decode(BarCore.Layout.self, from: v1)
        let edge = Boundary(divider: CGPoint(x: 100, y: 16), toggle: CGPoint(x: 140, y: 16), tolerance: 8)
        let a = extra("a", x: 65)
        let b = extra("b", x: 185)
        layout.measure([a,b], at: edge)
        layout.addShortcut(b)
        layout.move(b.id, to: 0, among: [a,b])
        layout = try JSONDecoder().decode(BarCore.Layout.self, from: JSONEncoder().encode(layout))
        layout.measure([a,b], at: edge)
        XCTAssertEqual(layout.hidden, [a.id])
        XCTAssertTrue(layout.isShortcut(b.id))
        XCTAssertEqual(layout.row(from: [a,b]).map(\.id), ["b", "a"])
        var removed = layout
        removed.forget(b.id)
        XCTAssertFalse(removed.inRow(b.id))
        XCTAssertFalse(removed.order.contains(b.id))
        let moved = extra("b", x: 76)
        layout.measure([moved], at: edge)
        XCTAssertTrue(layout.hidden.contains(b.id))
        XCTAssertFalse(layout.isShortcut(b.id))
        XCTAssertEqual(layout.row(from: [a,moved]).map(\.id), ["b", "a"])
        layout.measure([b], at: edge)
        XCTAssertFalse(layout.inRow(b.id))
    }
}
