import AppKit
import BarCore

extension StatusWindow {
    // Use the native window for both clicks and moves, including hosted menu extras.
    func event(_ type: CGEventType, source: CGEventSource, at point: CGPoint,
               target: Int64, moving: Bool) -> CGEvent? {
        let right = type == .rightMouseDown || type == .rightMouseUp
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: right ? .right : .left) else { return nil }
        event.flags = moving && type != .leftMouseUp ? .maskCommand : []
        if !moving { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        event.setIntegerValueField(.eventSourceUserData, value: Int64.random(in: 1...Int64.max))
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: target)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: target)
        // Some status hosts read the window number from this Quartz field (Ice).
        if let field = CGEventField(rawValue: 0x33) { event.setIntegerValueField(field, value: target) }
        return event
    }

    func click(_ item: Extra, secondary: Bool) -> Bool {
        let point = CGPoint(x: rect.midX, y: rect.midY)
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = event(secondary ? .rightMouseDown : .leftMouseDown, source: source, at: point, target: id, moving: false),
              let up = event(secondary ? .rightMouseUp : .leftMouseUp, source: source, at: point, target: id, moving: false),
              Access.granted, StatusWindow.match(item, in: StatusWindow.visible()) == self else { return false }
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}
