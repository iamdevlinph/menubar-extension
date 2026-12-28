import Foundation
import CoreGraphics

/// A running process that can own more than one menu extra.
public struct Owner: Hashable, Sendable {
    public let key: String
    public let pid: Int32
    public let name: String

    public init(key: String, pid: Int32, name: String) {
        self.key = key
        self.pid = pid
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "App \(pid)" : name
    }
}

public struct Extra: Identifiable, Equatable, Sendable {
    public let id: String
    public var owner: Owner
    public var title: String
    public var detail: String
    public var center: CGPoint?
    public var available: Bool

    public init(id: String, owner: Owner, title: String?, detail: String = "",
                center: CGPoint? = nil, available: Bool = true) {
        self.id = id
        self.owner = owner
        let text = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = text.isEmpty ? owner.name : text
        self.detail = detail
        self.center = center
        self.available = available
    }

    /// Length prefixes prevent collisions when app and item identifiers contain separators.
    public static func key(owner: String, identifier: String?, index: Int, occurrence: Int) -> String {
        let prefix = "\(owner.utf8.count):\(owner)/"
        guard let identifier, !identifier.isEmpty else { return prefix + "slot/\(index)" }
        return prefix + "\(identifier.utf8.count):\(identifier)/\(occurrence)"
    }
}

/// Global AX coordinates have their origin at the primary display's top left.
/// The divider's location is measured only while the original icons are exposed.
public struct Boundary: Sendable {
    public let divider: CGPoint
    public let toggle: CGPoint
    public let tolerance: CGFloat

    public init(divider: CGPoint, toggle: CGPoint, tolerance: CGFloat) {
        self.divider = divider
        self.toggle = toggle
        self.tolerance = tolerance
    }

    public var safeToFold: Bool {
        divider.x.isFinite && toggle.x.isFinite && divider.x < toggle.x
            && abs(divider.y - toggle.y) <= tolerance
    }

    public func isLeft(_ point: CGPoint?) -> Bool? {
        guard safeToFold, let point, point.x.isFinite, point.y.isFinite,
              abs(point.y - divider.y) <= tolerance, point.x != divider.x else { return nil }
        // A wide hidden group can report negative positions, even on a single screen.
        return point.x < divider.x
    }
}

public struct Layout: Codable, Equatable, Sendable {
    public var folded = false
    public private(set) var hidden: Set<String> = []
    public private(set) var order: [String] = []
    // Optional for layouts saved by 1.0.0. A shortcut is an explicit tray entry,
    // never evidence that the native menu extra has moved.
    private var shortcuts: Set<String>?
    // Keep stable identifiers, never an AX title or a live accessibility handle.
    private var owners: [String: String] = [:]

    public init() {}

    public func inRow(_ id: String) -> Bool {
        hidden.contains(id) || isShortcut(id)
    }

    public func isShortcut(_ id: String) -> Bool {
        shortcuts?.contains(id) == true
    }

    public mutating func addShortcut(_ item: Extra) {
        guard item.available, !hidden.contains(item.id) else { return }
        if shortcuts == nil { shortcuts = [] }
        shortcuts?.insert(item.id)
        remember(item)
    }

    public mutating func forget(_ id: String) {
        shortcuts?.remove(id)
        hidden.remove(id)
        owners.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    private mutating func remember(_ item: Extra) {
        if inRow(item.id) {
            owners[item.id] = item.owner.key
        } else {
            owners.removeValue(forKey: item.id)
            order.removeAll { $0 == item.id }
        }
    }

    public mutating func measure(_ items: [Extra], at edge: Boundary) {
        for item in items where item.available {
            guard let isLeft = edge.isLeft(item.center) else { continue }
            if isLeft {
                // A later native drag replaces a shortcut in its existing slot.
                shortcuts?.remove(item.id)
                hidden.insert(item.id)
            } else {
                hidden.remove(item.id)
            }
            remember(item)
        }
    }

    public func row(from items: [Extra]) -> [Extra] {
        let selected = items.filter { inRow($0.id) }
        // Items with no explicit ordering follow their native left-to-right order.
        let ordered = order.compactMap { key in selected.first { $0.id == key } }
        return ordered + selected.filter { !order.contains($0.id) }
    }


    /// Leave a slot for each absent app. A relaunch restores that slot without
    /// undoing any reordering the user did while the app was closed.
    public mutating func move(_ id: String, to index: Int, among items: [Extra]) {
        var ids = row(from: items).map(\.id)
        guard let source = ids.firstIndex(of: id), ids.indices.contains(index) else { return }
        let active = Set(ids)
        ids.remove(at: source)
        ids.insert(id, at: index)
        var next = ids.makeIterator()
        let old = order
        order = old.map { key in active.contains(key) ? (next.next() ?? key) : key }
        order.append(contentsOf: next)
    }

    public mutating func followMenuBar() {
        order = []
    }

    /// An empty scan is not proof that a status item was removed. Keep its tile
    /// while its process lives. A stale tile never holds an actionable AX reference.
    public func reconcile(_ fresh: [Extra], previous: [Extra], running: [Owner]) -> [Extra] {
        let live = Dictionary(uniqueKeysWithValues: running.map { ($0.key, $0) })
        var ids = Set<String>()
        var result = fresh.filter { live[$0.owner.key]?.pid == $0.owner.pid && ids.insert($0.id).inserted }

        for var item in previous where !ids.contains(item.id) {
            guard let owner = live[item.owner.key] else { continue }
            if owner.pid != item.owner.pid {
                item.detail = ""
                item.title = owner.name
                item.center = nil
            }
            item.owner = owner
            item.available = false
            result.append(item)
            ids.insert(item.id)
        }
        // Also support a cold start where an already hidden extra is temporarily absent.
        for (id, key) in owners where !ids.contains(id) {
            guard let owner = live[key] else { continue }
            result.append(Extra(id: id, owner: owner, title: owner.name, available: false))
        }
        return result.sorted {
            let lhs = $0.center?.x ?? .greatestFiniteMagnitude
            let rhs = $1.center?.x ?? .greatestFiniteMagnitude
            if lhs != rhs { return lhs < rhs }
            if $0.title != $1.title { return $0.title < $1.title }
            return $0.id < $1.id
        }
    }
}
