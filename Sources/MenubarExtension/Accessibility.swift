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

/// Remote Accessibility calls run away from the main queue.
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

    static func visible(includeOffscreen: Bool = false) -> [StatusWindow] {
        var options: CGWindowListOption = [.excludeDesktopElements]
        if !includeOffscreen { options.insert(.optionOnScreenOnly) }
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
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

enum MoveResult {
    case sent, busy, missing, unavailable, deliveryFailed

    var message: String {
        switch self {
        case .busy: return "Release the mouse and modifier keys and try again."
        case .missing: return "Couldn’t locate a unique menu bar icon. Refresh and try again."
        case .unavailable: return "The destination is out of reach. Choose More → Restore Controls."
        case .deliveryFailed: return "Couldn’t send the move. Check Accessibility and try again."
        case .sent: return "macOS didn’t confirm the move. Try Command-dragging the original across the divider."
        }
    }
}

// Adapted from Ice's MenuBarItemManager (Jordan Baird, GPL-3.0).
// Forward only our tagged mouse event after WindowServer has processed it.
private final class MoveRelay {
    let pid: pid_t
    var pending: CGEvent?
    init(pid: pid_t) { self.pid = pid }

    func deliver(down: CGEvent, up: CGEvent) -> Bool {
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: CGEventMask(mask), callback: { _, type, event, context in
                if let context {
                    let relay = Unmanaged<MoveRelay>.fromOpaque(context).takeUnretainedValue()
                    if let sent = relay.pending, type == sent.type,
                       event.getIntegerValueField(.eventSourceUserData) == sent.getIntegerValueField(.eventSourceUserData) {
                        relay.pending = nil
                        sent.postToPid(relay.pid)
                        CFRunLoopStop(CFRunLoopGetCurrent())
                        return nil
                    }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let loop = CFRunLoopGetCurrent()
        let mode = "MenubarExtension.Move" as CFString
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(loop, source, CFRunLoopMode(mode))
        defer {
            CFRunLoopRemoveSource(loop, source, CFRunLoopMode(mode))
            CFMachPortInvalidate(tap)
        }
        for event in [down, up] {
            pending = event
            event.post(tap: .cgSessionEventTap)
            CFRunLoopRunInMode(CFRunLoopMode(mode), 0.15, false)
            if pending != nil {
                // Always release a possibly delivered mouse-down.
                up.postToPid(pid)
                return false
            }
            if event === down { Thread.sleep(forTimeInterval: 0.05) }
        }
        return true
    }
}

extension ExtrasScanner {
    static var inputSettled: Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
            && !CGEventSource.buttonState(.combinedSessionState, button: .left)
            && !CGEventSource.buttonState(.combinedSessionState, button: .right)
            && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved) >= 0.1
    }

    static func move(_ item: Extra, hidden: Bool, at edge: Boundary, dividerWidth: CGFloat,
                     dividerID: Int64, visibleStrip: CGRect, slot: VisibleSlot?, outside: CGPoint) -> MoveResult {
        guard Access.granted, edge.safeToFold,
              let current = targets(for: item.owner).first(where: { $0.item.id == item.id }),
              let start = current.item.center, edge.isLeft(start) != nil else { return .missing }
        let anchors = (slot?.neighbours ?? []).compactMap { anchor in
            targets(for: anchor.owner).first { $0.item.id == anchor.id }?.item
        }
        guard anchors.count == (slot?.neighbours.count ?? 0),
              anchors.allSatisfy({ edge.isLeft($0.center) == false }) else { return .missing }
        if MoveCheck.confirmed(current.item, hidden: hidden, slot: slot, observed: anchors, edge: edge) { return .sent }
        let windows = StatusWindow.visible()
        guard visibleStrip.contains(start),
              let window = StatusWindow.match(current.item, in: windows) else { return .missing }
        let distance = max(1, dividerWidth / 2 - 1)
        var end = CGPoint(x: edge.divider.x + (hidden ? -distance : distance), y: edge.divider.y)
        var destination = dividerID
        if let slot, !slot.neighbours.isEmpty {
            for anchor in anchors {
                guard let target = StatusWindow.match(anchor, in: windows),
                      target.id != window.id, target.rect.width >= 6 else { continue }
                let x = anchor.id == slot.left?.id ? target.rect.maxX - 2 : target.rect.minX + 2
                let point = CGPoint(x: x, y: target.rect.midY)
                guard visibleStrip.contains(point) else { continue }
                destination = target.id
                end = point
                break
            }
            if destination == dividerID { return .missing }
        }
        guard visibleStrip.contains(end), destination > 0 else { return .unavailable }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return .deliveryFailed }
        source.localEventsSuppressionInterval = 0
        func event(_ type: CGEventType, at point: CGPoint, target: Int64) -> CGEvent? {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                      mouseCursorPosition: point, mouseButton: .left) else { return nil }
            event.flags = type == .leftMouseDown ? .maskCommand : []
            event.setIntegerValueField(.eventSourceUserData, value: Int64.random(in: 1...Int64.max))
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(window.pid))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: target)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: target)
            if let field = CGEventField(rawValue: 0x33) {
                event.setIntegerValueField(field, value: target)
            }
            return event
        }
        // An offscreen press targets the window by ID without clicking the app below the pointer.
        guard let down = event(.leftMouseDown, at: outside, target: window.id),
              let up = event(.leftMouseUp, at: end, target: destination) else { return .deliveryFailed }
        guard inputSettled, Access.granted,
              NSRunningApplication.current.isActive else { return .busy }
        let original = CGEvent(source: nil)?.location
        defer {
            if let original, let point = CGEvent(source: nil)?.location, point == end || point == outside {
                CGWarpMouseCursorPosition(original)
            }
        }
        return MoveRelay(pid: window.pid).deliver(down: down, up: up) ? .sent : .deliveryFailed
    }
}

struct MoveCheck {
    private var remaining = 5

    mutating func beginAttempt() -> Bool {
        guard remaining > 0 else { return false }
        remaining -= 1
        return true
    }

    static func confirmed(_ item: Extra, hidden: Bool, slot: VisibleSlot?, observed: [Extra], edge: Boundary) -> Bool {
        edge.isLeft(item.center) == hidden && (slot?.contains(item, in: observed, at: edge) ?? true)
    }
}
