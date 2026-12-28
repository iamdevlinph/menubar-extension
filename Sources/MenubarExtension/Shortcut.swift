import AppKit
import Combine
import Carbon.HIToolbox

struct Modifiers: OptionSet, Hashable, Codable {
    let rawValue: UInt32
    static let control = Self(rawValue: UInt32(controlKey))
    static let option = Self(rawValue: UInt32(optionKey))
    static let shift = Self(rawValue: UInt32(shiftKey))
    static let command = Self(rawValue: UInt32(cmdKey))

    var symbols: String {
        var label = ""
        if contains(.control) { label += "⌃" }
        if contains(.option) { label += "⌥" }
        if contains(.shift) { label += "⇧" }
        if contains(.command) { label += "⌘" }
        return label
    }

    static func from(_ flags: NSEvent.ModifierFlags) -> Self {
        var result: Self = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }
}

// Identify shortcuts by the physical key and modifier mask, never the typed character.
struct KeyChord: Hashable, Codable {
    let code: UInt32
    let modifiers: Modifiers
}

struct Shortcut: Codable, Equatable {
    let chord: KeyChord
    let label: String
    var display: String { chord.modifiers.symbols + label }

    init(code: Int, modifiers: Modifiers, label: String) {
        self.chord = KeyChord(code: UInt32(code), modifiers: modifiers)
        self.label = label
    }

    init?(event: NSEvent) {
        let modifiers = Modifiers.from(event.modifierFlags)
        guard !modifiers.intersection([.control, .option, .command]).isEmpty else { return nil }
        let code = Int(event.keyCode)
        let key = Self.specialKeys[code] ?? event.characters(byApplyingModifiers: [])?.uppercased()
        guard let key, !key.isEmpty, key.rangeOfCharacter(from: .controlCharacters) == nil else {
            return nil
        }
        self.init(code: code, modifiers: modifiers, label: key)
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Tab: "⇥", kVK_Return: "↩", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞",
        kVK_PageDown: "⇟", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_ANSI_KeypadEnter: "⌤",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16",
        kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]
}

extension Shortcut {
    static let standard = Shortcut(code: kVK_ANSI_M, modifiers: [.control, .option], label: "M")
}

/// The sole global registration is paused only while the settings window
/// is key and listening for a replacement. A conflict retains the last binding.
@MainActor
final class ShortcutController: ObservableObject {
    @Published private(set) var binding: Shortcut?
    @Published private(set) var recording = false
    @Published private(set) var message: String?
    private let keys = HotKeys()
    private var monitor: Any?
    private let storage = "trayShortcut"

    func start(toggle: @escaping () -> Void) {
        let saved = UserDefaults.standard
        if !saved.bool(forKey: "shortcutDisabled") {
            binding = saved.data(forKey: storage).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .standard
        }
        keys.onPress = { _ in toggle() }
        activate()
    }

    func activate() {
        guard !recording else { return }
        let failed = keys.sync(Set([binding?.chord].compactMap { $0 }), reset: true)
        message = failed.isEmpty ? nil : "Shortcut unavailable. Choose another combination."
    }

    func change(_ candidate: Shortcut?) {
        cancel()
        if let candidate, !keys.sync([candidate.chord]).isEmpty {
            activate()
            message = "That shortcut is in use. Choose a different one."
            return
        }
        binding = candidate
        UserDefaults.standard.set(candidate == nil, forKey: "shortcutDisabled")
        if let candidate {
            UserDefaults.standard.set(try? JSONEncoder().encode(candidate), forKey: storage)
        } else {
            UserDefaults.standard.removeObject(forKey: storage)
            keys.sync([])
        }
        message = nil
    }

    func record() {
        if recording { cancel(); return }
        keys.sync([])
        recording = true
        message = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording else { return event }
            if event.keyCode == kVK_Escape { self.cancel() }
            else if let new = Shortcut(event: event) { self.change(new) }
            else { self.message = "Include Control, Option or Command." }
            return nil
        }
    }

    func cancel() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        activate()
    }

    func stop() {
        cancel()
        keys.shutdown()
    }
}
