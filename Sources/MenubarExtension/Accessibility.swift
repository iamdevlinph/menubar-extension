import AppKit
import ApplicationServices
import BarCore

enum Access {
    static var granted: Bool { AXIsProcessTrusted() }

    static func request() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    @MainActor static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// All remote Accessibility calls run away from the main queue. No persistent
/// accessibility handles, screenshots, global event taps or synthesized mouse clicks.
enum ExtrasScanner {
    enum Outcome { case opened, uncertain, unsupported, missing }

    private struct Target {
        let item: Extra
        let element: AXUIElement
    }

    @MainActor static func owners() -> [Owner] {
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier > 0 && $0.processIdentifier != own && !$0.isTerminated
                && ($0.activationPolicy != .prohibited || $0.bundleIdentifier != nil)
        }.sorted { $0.processIdentifier < $1.processIdentifier }

        var counts: [String: Int] = [:]
        return apps.map { app in
            let base = app.bundleIdentifier ?? app.bundleURL?.path ?? app.executableURL?.path
                ?? "process-\(app.processIdentifier)"
            let index = counts[base, default: 0]
            counts[base] = index + 1
            let key = "\(base.utf8.count):\(base):\(index)"
            return Owner(key: key, pid: app.processIdentifier,
                         name: app.localizedName ?? app.bundleIdentifier ?? base)
        }
    }

    static func scan(_ owners: [Owner]) -> [Extra] {
        guard Access.granted else { return [] }
        // A bounded number of workers keeps a slow background utility from
        // blocking the editor. Join before returning the snapshot.
        let workers = OperationQueue()
        workers.qualityOfService = .userInitiated
        workers.maxConcurrentOperationCount = 6
        let output = ScanBuffer()
        for owner in owners {
            workers.addOperation {
                autoreleasepool {
                    output.append(targets(for: owner).map(\.item))
                }
            }
        }
        workers.waitUntilAllOperationsAreFinished()
        return output.items
    }

    static func open(_ item: Extra, contextMenu: Bool) -> Outcome {
        guard Access.granted,
              let target = targets(for: item.owner).first(where: { $0.item.id == item.id }) else {
            return .missing
        }
        let element = target.element
        AXUIElementSetMessagingTimeout(element, 0.8)
        var code = AXUIElementPerformAction(element, (contextMenu ? kAXShowMenuAction : kAXPressAction) as CFString)
        // A timeout can mean the target is in a modal menu loop. Retrying could
        // immediately dismiss the menu it just opened.
        if !contextMenu && (code == .actionUnsupported || code == .notImplemented) {
            code = AXUIElementPerformAction(element, kAXShowMenuAction as CFString)
        }
        switch code {
        case .success: return .opened
        case .cannotComplete: return .uncertain
        case .invalidUIElement, .apiDisabled: return .missing
        default: return .unsupported
        }
    }

    private static func targets(for owner: Owner) -> [Target] {
        let app = AXUIElementCreateApplication(owner.pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        guard let raw = attribute(app, "AXExtrasMenuBar"),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return [] }
        let bar = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(bar, 0.18)
        guard let children = attribute(bar, kAXChildrenAttribute) as? [AXUIElement] else { return [] }

        var occurrences: [String: Int] = [:]
        return children.enumerated().map { index, child in
            AXUIElementSetMessagingTimeout(child, 0.18)
            let fields = attributes(child)
            let identifier = text(fields["AXIdentifier"])
            let ordinal = occurrences[identifier, default: 0]
            occurrences[identifier] = ordinal + 1
            let id = Extra.key(owner: owner.key, identifier: identifier, index: index, occurrence: ordinal)
            let description = [text(fields[kAXDescriptionAttribute]), text(fields[kAXTitleAttribute])]
                .first(where: { !$0.isEmpty }) ?? ""
            let multiple = children.count > 1
            let name = multiple ? "\(owner.name) \(index + 1)" : owner.name
            let title = multiple && !description.isEmpty && description != owner.name ? description : name
            let detail = title == description ? name : description
            let item = Extra(id: id, owner: owner, title: title, detail: detail, center: center(fields))
            return Target(item: item, element: child)
        }
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func attributes(_ element: AXUIElement) -> [String: Any] {
        let keys = ["AXIdentifier", kAXDescriptionAttribute, kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute]
        var result: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &result)
        if status == .success, let values = result as? [Any], values.count == keys.count {
            return Dictionary(uniqueKeysWithValues: zip(keys, values))
        }
        var fields: [String: Any] = [:]
        if status != .cannotComplete {
            for key in keys { fields[key] = attribute(element, key) }
        }
        return fields
    }

    private static func text(_ raw: Any?) -> String {
        guard let string = raw as? String else { return "" }
        let flat = string.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(flat.prefix(100))
    }

    private static func center(_ fields: [String: Any]) -> CGPoint? {
        guard let origin = fields[kAXPositionAttribute], let size = fields[kAXSizeAttribute],
              CFGetTypeID(origin as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(size as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s),
              p.x.isFinite, p.y.isFinite, s.width > 0, s.height > 0 else { return nil }
        return CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
    }
}

private final class ScanBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Extra] = []

    func append(_ batch: [Extra]) {
        guard !batch.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        storage.append(contentsOf: batch)
    }

    var items: [Extra] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

/// Reconcile Accessibility identity with the actual on-screen status window.
/// Some releases of macOS host third-party extras in Control Center.
struct StatusWindow: Equatable, Sendable {
    let id: Int64
    let pid: Int32
    let rect: CGRect
    let hosted: Bool

    static func visible() -> [StatusWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                kCGNullWindowID) as? [[String: Any]] ?? []
        let hosts = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter")
            .map(\.processIdentifier))
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let id = info[kCGWindowNumber as String] as? Int64,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer >= Int(CGWindowLevelForKey(.mainMenuWindow)),
                  layer <= Int(CGWindowLevelForKey(.statusWindow)),
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !rect.isEmpty, rect.height <= 60, rect.width <= 480 else { return nil }
            return StatusWindow(id: id, pid: pid, rect: rect, hosted: hosts.contains(pid))
        }
    }

    static func match(_ item: Extra, in windows: [StatusWindow]) -> StatusWindow? {
        guard item.available, let start = item.center else { return nil }
        let matches = windows.filter {
            ($0.pid == item.owner.pid || $0.hosted) && $0.rect.contains(start)
                && abs($0.rect.midX - start.x) <= 3 && abs($0.rect.midY - start.y) <= 5
        }
        return matches.count == 1 ? matches.first : nil
    }
}

/// The insertion index is measured after taking the dragged item out.
struct VisibleSlot: Sendable {
    let left: Extra?
    let right: Extra?
    var neighbours: [Extra] { [left, right].compactMap { $0 } }

    init(in entries: [Extra], excluding id: String, index: Int) {
        let remaining = entries.filter { $0.id != id }
        let i = min(max(index, 0), remaining.count)
        left = i > 0 ? remaining[i - 1] : nil
        right = i < remaining.count ? remaining[i] : nil
    }

    func contains(_ item: Extra, in observed: [Extra], at edge: Boundary) -> Bool {
        guard let x = item.center?.x, edge.isLeft(item.center) == false else { return false }
        for anchor in neighbours {
            guard let found = observed.first(where: { $0.id == anchor.id && $0.owner == anchor.owner }),
                  let center = found.center, edge.isLeft(center) == false,
                  anchor.id == left?.id ? center.x < x : center.x > x else { return false }
        }
        return true
    }
}

extension ExtrasScanner {
    /// Only address a live, unambiguous extra. Resolve it again after the
    /// collapsed group has finished expanding and target the real divider edge.
    static func move(_ item: Extra, hidden: Bool, at edge: Boundary, dividerWidth: CGFloat,
                     dividerID: Int64, visibleStrip: CGRect, slot: VisibleSlot?) -> Bool {
        guard Access.granted, edge.safeToFold,
              let current = targets(for: item.owner).first(where: { $0.item.id == item.id }),
              let start = current.item.center, let side = edge.isLeft(start) else { return false }
        if side == hidden && slot == nil { return false }
        let windows = StatusWindow.visible()
        guard visibleStrip.contains(start),
              let window = StatusWindow.match(current.item, in: windows),
              let source = CGEventSource(stateID: .hidSystemState),
              !CGEventSource.buttonState(.combinedSessionState, button: .left) else { return false }
        let distance = max(1, dividerWidth / 2 - 1)
        var end = CGPoint(x: edge.divider.x + (hidden ? -distance : distance), y: edge.divider.y)
        var destination = dividerID
        if let slot, !slot.neighbours.isEmpty {
            // Status windows may have moved since the editor was opened.
            // Prefer the trailing edge of the previous item, or use the
            // leading edge of the next one if the previous one is unavailable.
            for anchor in slot.neighbours where anchor.available {
                guard let live = targets(for: anchor.owner).first(where: { $0.item.id == anchor.id }),
                      edge.isLeft(live.item.center) == false,
                      let target = StatusWindow.match(live.item, in: windows),
                      target.id != window.id, target.rect.width >= 6 else { continue }
                let x = anchor.id == slot.left?.id ? target.rect.maxX - 2 : target.rect.minX + 2
                let point = CGPoint(x: x, y: target.rect.midY)
                guard visibleStrip.contains(point) else { continue }
                destination = target.id
                end = point
                break
            }
            if destination == dividerID && slot.left != nil { return false }
        }
        guard visibleStrip.contains(end), destination > 0 else { return false }
        let steps = 8
        let events: [CGEvent] = (0...(steps + 1)).compactMap { index in
            let type: CGEventType = index == 0 ? .leftMouseDown : (index > steps ? .leftMouseUp : .leftMouseDragged)
            let t = CGFloat(min(index, steps)) / CGFloat(steps)
            let p = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p,
                                      mouseButton: .left) else { return nil }
            let target = type == .leftMouseUp ? destination : window.id
            event.flags = type == .leftMouseUp ? [] : .maskCommand
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(window.pid))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: target)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: target)
            // Some AppKit status hosts also read the window number from this
            // undocumented Quartz field. It is only a hint. Recheck via AX.
            if let windowNumber = CGEventField(rawValue: 0x33) {
                event.setIntegerValueField(windowNumber, value: target)
            }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            return event
        }
        guard events.count == steps + 2 else { return false }
        for event in events {
            event.postToPid(window.pid)
            Thread.sleep(forTimeInterval: 0.016)
        }
        return true
    }
}
