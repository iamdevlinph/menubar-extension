import XCTest
import CoreGraphics
import BarCore
@testable import MenubarExtension

final class LayoutTests: XCTestCase {
    private let edge = Boundary(divider: CGPoint(x: 200, y: 12), toggle: CGPoint(x: 240, y: 12), tolerance: 15)
    private func icon(_ i: Int, pid: Int32 = 42) -> Extra {
        let key = "app-\(i)"
        return Extra(id: Extra.key(owner: key, identifier: nil, index: 0, occurrence: 0),
                     owner: Owner(key: key, pid: pid, name: "App \(i)"),
                     title: nil, detail: "private content", center: CGPoint(x: i * 23, y: 12))
    }
    private var apps: [Extra] { (0...9).map { icon($0) } }

    func testMeasurement() {
        var layout = BarCore.Layout()
        layout.measure(apps, at: edge)
        XCTAssertEqual(layout.hidden.count, 9)
        XCTAssertFalse(layout.inRow(icon(9).id))
        XCTAssertEqual(edge.isLeft(CGPoint(x: -470, y: 12)), true)
        XCTAssertNil(edge.isLeft(CGPoint(x: 201, y: 180)))
        XCTAssertNil(edge.isLeft(CGPoint(x: 200, y: 12)))
        XCTAssertNil(edge.isLeft(nil))
        let reversed = Boundary(divider: edge.toggle, toggle: edge.divider, tolerance: 12)
        XCTAssertFalse(reversed.safeToFold)
        layout.measure(apps, at: reversed)
        XCTAssertEqual(layout.hidden.count, 9)
    }

    func testLegacyShortcutsNeedMeasuredPositionsBeforeJoiningTheTray() throws {
        let a = icon(1), b = icon(2), c = icon(9)
        let data = Data("""
        {"folded":true,"hidden":["\(a.id)"],"shortcuts":["\(b.id)","\(c.id)"],
         "order":["\(c.id)","\(b.id)","\(a.id)"],
         "owners":{"\(a.id)":"app-1","\(b.id)":"app-2","\(c.id)":"app-9"}}
        """.utf8)
        var layout = try JSONDecoder().decode(BarCore.Layout.self, from: data)
        let items = [a, b, c]
        XCTAssertTrue(layout.folded)
        XCTAssertEqual(layout.row(from: items), [a])
        let cold = layout.reconcile([], previous: [], running: items.map(\.owner))
        XCTAssertEqual(cold.map(\.id), [a.id])

        layout.measure([c], at: edge)
        XCTAssertEqual(layout.order, [b.id, a.id])
        let saved = try JSONEncoder().encode(layout)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("shortcuts"))
        layout = try JSONDecoder().decode(BarCore.Layout.self, from: saved)
        layout.measure(items, at: edge)
        XCTAssertEqual(layout.row(from: items), [b, a])
    }

    func testDragAcrossRowsSurvivesSavingAndRescanning() throws {
        var layout = BarCore.Layout()
        layout.measure(apps, at: edge)
        var moved = apps
        moved[1].center = CGPoint(x: 150, y: 12)
        layout.rememberPositions(moved, at: edge)
        let expected = [0,2,3,4,5,6,1,7,8].map { icon($0) }
        XCTAssertEqual(layout.row(from: apps), expected)
        let data = try JSONEncoder().encode(layout)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private content"))
        var loaded = try JSONDecoder().decode(BarCore.Layout.self, from: data)
        loaded.measure(apps, at: edge)
        XCTAssertEqual(loaded.row(from: apps), expected)
        loaded.rememberPositions(apps, at: edge)
        XCTAssertEqual(loaded.row(from: apps), Array(apps.prefix(9)))
    }

    func testUnavailableRetainsTitleThenReattachesToRelaunchedOwner() {
        var layout = BarCore.Layout()
        let a = icon(3)
        layout.measure([a], at: edge)
        let missing = layout.reconcile([], previous: [a], running: [a.owner])
        XCTAssertEqual(missing.first?.available, false)
        XCTAssertEqual(missing.first?.title, a.owner.name)
        let relaunch = icon(3, pid: 53)
        let stale = layout.reconcile([a], previous: missing, running: [relaunch.owner])
        XCTAssertEqual(stale.first?.owner.pid, 53)
        XCTAssertEqual(stale.first?.available, false)
        XCTAssertNil(stale.first?.center)
        XCTAssertEqual(stale.first?.detail, "")
        let back = layout.reconcile([relaunch, relaunch], previous: stale, running: [relaunch.owner])
        XCTAssertEqual(back, [relaunch])
        XCTAssertEqual(layout.row(from: back), [relaunch])
        XCTAssertTrue(layout.reconcile([], previous: back, running: []).isEmpty)
        let cold = layout.reconcile([], previous: [], running: [a.owner])
        XCTAssertEqual(cold.first?.id, a.id)
        XCTAssertEqual(cold.first?.available, false)
        layout.forget(a.id)
        XCTAssertTrue(layout.reconcile([], previous: [], running: [a.owner]).isEmpty)
    }

    func testAbsentAppKeepsPositionAndVisibleItemsAreRemoved() {
        var layout = BarCore.Layout()
        layout.measure(apps, at: edge)
        var moved = apps
        moved[8].center = CGPoint(x: 15, y: 12)
        layout.rememberPositions(moved, at: edge)
        moved[7].center = CGPoint(x: -10, y: 12)
        layout.rememberPositions(Array(moved.prefix(8)), at: edge)
        XCTAssertEqual(layout.row(from: apps).first?.id, icon(7).id)
        XCTAssertEqual(layout.row(from: apps)[1].id, icon(8).id)
        var restored = icon(8)
        restored.center = CGPoint(x: 300, y: 12)
        layout.measure([restored], at: edge)
        XCTAssertFalse(layout.inRow(restored.id))
        XCTAssertFalse(layout.order.contains(restored.id))
        let old = layout
        layout.rememberPositions([restored], at: edge)
        layout.rememberPositions([], at: edge)
        XCTAssertEqual(layout, old)
    }

    func testSlotAndRepeatedIdentifiersRemainDistinct() {
        let keys = [
            Extra.key(owner: "a/b", identifier: "tag", index: 0, occurrence: 0),
            Extra.key(owner: "a/b", identifier: "tag", index: 1, occurrence: 1),
            Extra.key(owner: "a", identifier: "b/tag", index: 0, occurrence: 0),
            Extra.key(owner: "a/b", identifier: nil, index: 0, occurrence: 0),
            Extra.key(owner: "a/b", identifier: nil, index: 1, occurrence: 0)
        ]
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(Extra(id: "test", owner: icon(0).owner, title: " \n ").title, "App 0")
    }

    func testShortcutAndVersion() throws {
        XCTAssertEqual(Shortcut.standard.display, "⌃⌥M")
        XCTAssertEqual(try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(Shortcut.standard)), .standard)
        XCTAssertEqual(AboutInfo.versionLabel(["CFBundleShortVersionString": "0.1.0"]), "Version 0.1.0")
        XCTAssertEqual(AboutInfo.versionLabel(nil), "Development build")
    }
}
