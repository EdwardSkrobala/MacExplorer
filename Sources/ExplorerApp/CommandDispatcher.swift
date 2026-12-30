import AppKit
import ExplorerCore

/// Turns key presses into commands, following the key bindings.
@MainActor final class CommandDispatcher {
    private let bindings: KeyBindings
    var handlers: [Command: () -> Void] = [:]
    /// Whether a command makes sense right now; if not, its key is left to the responder chain.
    var isAvailable: (Command) -> Bool = { _ in true }

    init(bindings: KeyBindings) {
        self.bindings = bindings
    }

    /// True if the event ran a command and must go no further.
    func handle(_ event: NSEvent, firstResponderIsTextInput: Bool) -> Bool {
        guard let chord = KeyChord(event: event) else { return false }
        // Other keys belong to the text being edited.
        if firstResponderIsTextInput, !chord.modifiers.contains(.command), !Self.functionKeys.contains(chord.key) {
            return false
        }
        guard let command = bindings.command(for: chord), let handler = handlers[command], isAvailable(command)
        else { return false }
        handler()
        return true
    }

    private static let functionKeys: Set<String> = ["f2", "f5"]
}

extension KeyChord {
    /// Keys that are named rather than identified by their character, by virtual key code.
    private static let namedKeys: [UInt16: String] = [
        36: "return", 76: "return", 48: "tab", 49: "space", 51: "delete", 53: "escape",
        96: "f5", 120: "f2", 123: "left", 124: "right", 125: "down", 126: "up",
    ]

    /// The chord a key-down event stands for; nil if it has no key we can name.
    init?(event: NSEvent) {
        var modifiers: KeyModifiers = []
        let flags: [(NSEvent.ModifierFlags, KeyModifiers)] = [
            (.command, .command), (.option, .option), (.control, .control), (.shift, .shift),
        ]
        for (flag, modifier) in flags where event.modifierFlags.contains(flag) {
            modifiers.insert(modifier)
        }
        guard let key = Self.namedKeys[event.keyCode] ?? event.charactersIgnoringModifiers, !key.isEmpty
        else { return nil }
        self.init(key: key, modifiers: modifiers)
    }
}
