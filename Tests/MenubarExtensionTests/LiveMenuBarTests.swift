#if DEBUG
import AppKit
import BarCore
import XCTest
@testable import MenubarExtension

/// Opt in only on an interactive Mac. Own every status item involved in the test.
final class LiveMenuBarTests: XCTestCase {
    @MainActor private var clicks: [NSEvent.EventType] = []
    @MainActor @objc private func recordClick() {
        if let event = NSApp.currentEvent { clicks.append(event.type) }
    }

    @MainActor
    func testMoveAcrossChevronAndBack() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MENUBAR_LIVE_TEST"] == "1")
        XCTAssertTrue(Access.granted)
        guard Access.granted else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            defer {
                app.stop(nil)
                app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
            }
            do { try await self.exercise(app) } catch { XCTFail(String(describing: error)) }
        }
        app.run()
    }

    @MainActor
    private func exercise(_ app: NSApplication) async throws {
        let saved = UserDefaults.standard.object(forKey: "layout-v1")
        defer { UserDefaults.standard.set(saved, forKey: "layout-v1") }
        let previous = NSWorkspace.shared.frontmostApplication
        let pointer = CGEvent(source: nil)?.location
        let bar = NSStatusBar.system
        let fixtures = ["A","","⌄"].enumerated().map { index, title in
            let item = bar.statusItem(withLength: NSStatusItem.squareLength)
            let key = UUID().uuidString
            UserDefaults.standard.set(index + 1, forKey: "NSStatusItem Preferred Position " + key)
            item.autosaveName = key
            item.button?.title = title
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item.button?.target = self
            item.button?.action = #selector(recordClick)
            item.button?.setAccessibilityIdentifier("Fixture" + title)
            return item
        }
        defer {
            for item in fixtures {
                let key = item.autosaveName!
                bar.removeStatusItem(item)
                UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position " + key)
            }
            if let pointer { CGWarpMouseCursorPosition(pointer) }
            if app.isActive { previous?.activate() }
        }
        app.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(700))
        let owner = Owner(key: "test", pid: getpid(), name: "Fixture")
        let windows = try fixtures.map { try XCTUnwrap($0.button?.window) }.sorted { $0.frame.minX < $1.frame.minX }
        let icon = windows[0], blank = windows[1], arrow = windows[2]
        let top = try XCTUnwrap(NSScreen.screens.first).frame.maxY
        func center(_ window: NSWindow) -> CGPoint { CGPoint(x: window.frame.midX, y: top - window.frame.midY) }
        let strip = MenuBarRegion(try XCTUnwrap(arrow.screen)).strip
        let visibleStrip = CGRect(x: strip.minX, y: top - strip.maxY, width: strip.width, height: strip.height)
        guard windows.allSatisfy({ visibleStrip.contains(center($0)) }) else {
            return XCTFail("Test items must be on the visible side of the notch.")
        }
        let spacer = try XCTUnwrap(fixtures.first { $0.button?.window === blank })
        let toggle = try XCTUnwrap(fixtures.first { $0.button?.window === arrow })
        for hide in [false, true] {
            let edge = MenuBarRegion.boundary(chevron: arrow.frame, top: top)
            let extras = await Task.detached { ExtrasScanner.scan([owner]) }.value
            let snapshot = StatusWindow.visible(includeOffscreen: true)
            let fixture = try XCTUnwrap(extras.first { StatusWindow.match($0, in: snapshot)?.id == Int64(icon.windowNumber) },
                                       "Detected \(extras.count) Accessibility items and \(snapshot.filter { $0.pid == owner.pid }.count) test windows")
            XCTAssertEqual(edge.isLeft(center(icon)), !hide)
            try await drag(fixture, edge: edge, hide: hide, top: top, spacer: spacer, arrow: toggle)
            guard (icon.frame.midX < arrow.frame.midX) == hide else {
                XCTFail("Original status item did not cross the chevron")
                return
            }
        }
    }

    @MainActor
    private func checkClicks(_ controller: BarController, top: CGFloat) async throws {
        defer { controller.closeTray() }
        for secondary in [false, true] {
            controller.toggleTray()
            try await Task.sleep(for: .milliseconds(350))
            let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? TrayPanel }.first { $0.isVisible })
            XCTAssertEqual(controller.row.count, 1)
            let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
            guard NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == panel.windowNumber
            else { throw XCTSkip("Test panel obscured") }
            let point = CGPoint(x: center.x, y: top - center.y)
            let types: [CGEventType] = secondary ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
            for type in types {
                let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                                                  mouseButton: secondary ? .right : .left))
                event.flags = []
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                event.post(tap: .cghidEventTap)
                try await Task.sleep(for: .milliseconds(80))
            }
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertFalse(panel.isVisible)
        }
        XCTAssertEqual(clicks, [.leftMouseUp, .rightMouseUp])
    }

    @MainActor
    private func drag(_ item: Extra, edge: Boundary, hide: Bool, top: CGFloat,
                      spacer: NSStatusItem, arrow: NSStatusItem) async throws {
        var layout = BarCore.Layout()
        layout.measure([item], at: edge)
        let controller = BarController.preview(items: [item], layout: layout, icons: [:])
        let window = controller.fixtureEditor(owner: item.owner, spacer: spacer, arrow: arrow)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); window.contentView = nil }
        try await Task.sleep(for: .milliseconds(300))
        func lanes(_ view: NSView) -> [EditorScroll] {
            if let lane = view as? EditorScroll { return [lane] }
            return view.subviews.flatMap(lanes)
        }
        let rows = lanes(try XCTUnwrap(window.contentView))
        let source = try XCTUnwrap(rows.first { $0.entries.first?.id == item.id })
        let target = try XCTUnwrap(rows.first { $0.entries.isEmpty })
        func point(_ lane: EditorScroll) throws -> CGPoint {
            let p = window.convertPoint(toScreen: lane.convert(CGPoint(x: 30, y: 30), to: nil))
            guard NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) == window.windowNumber
            else { throw XCTSkip("Test window obscured") }
            return CGPoint(x: p.x, y: top - p.y)
        }
        let start = try point(source), end = try point(target)
        XCTAssertEqual(start.y < end.y, hide)
        let events = try (0...12).map { step in
            let type: CGEventType = step == 0 ? .leftMouseDown : step == 12 ? .leftMouseUp : .leftMouseDragged
            let p = CGPoint(x: start.x, y: start.y + (end.y - start.y) * min(CGFloat(step)/10, 1))
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left))
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            return event
        }
        await Task.detached {
            for event in events {
                event.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(50))
            }
        }.value
        try await Task.sleep(for: .milliseconds(300))
        for _ in 0..<60 where controller.moving || controller.scanning {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(controller.layout.inRow(item.id), hide, controller.warning ?? "No move received")
        XCTAssertNil(controller.warning)
        XCTAssertTrue(clicks.isEmpty, "A drag must not invoke a menu")
        if hide && controller.layout.inRow(item.id) {
            try await checkClicks(controller, top: top)
            try await checkHiddenGroup(controller, item: item, spacer: spacer)
        }
    }

    @MainActor
    private func checkHiddenGroup(_ controller: BarController, item: Extra, spacer: NSStatusItem) async throws {
        let originalLength = spacer.length
        defer {
            controller.keepVisible()
            spacer.length = originalLength
        }
        controller.hideLeftSide()
        for _ in 0..<40 where controller.folding || controller.scanning {
            try await Task.sleep(for: .milliseconds(100))
        }
        let width = try XCTUnwrap(NSScreen.screens.map { $0.frame.width }.max())
        XCTAssertTrue(controller.folded && controller.correctlyPlaced)
        XCTAssertGreaterThanOrEqual(spacer.length, width)
        controller.toggleTray()
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? TrayPanel }.first { $0.isVisible })
        controller.screenChanged()
        controller.screenChanged()
        XCTAssertFalse(panel.isVisible)
        XCTAssertGreaterThanOrEqual(spacer.length, width)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(controller.layout.folded)
        let current = try XCTUnwrap(controller.row.first { $0.id == item.id && $0.owner.pid == getpid() })
        controller.open(current)
        XCTAssertGreaterThanOrEqual(spacer.length, width, "A tray click must not reveal the entire group")
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertGreaterThanOrEqual(spacer.length, width)
        // Simulate WindowServer losing the expanded width after another change.
        spacer.length = 1
        controller.screenChanged()
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(controller.folded && controller.correctlyPlaced)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(spacer.button?.window?.frame.width), width)
        XCTAssertTrue(controller.layout.inRow(item.id))
    }
}
#endif
