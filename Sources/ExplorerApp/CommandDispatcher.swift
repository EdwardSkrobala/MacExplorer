import AppKit
import ExplorerCore

/// Turns key presses into commands, following the key bindings.
@MainActor final class CommandDispatcher {
    private let bindings: KeyBindings
    var handlers: [Command: () -> Void] = [:]
    /// Whether a command makes sense right now; if not, its key is left to the responder chain.
    var isAvailable: (Command) -> Bool = { _ in true }
    /// Whether a chord that could be typing, such as ⌥D, runs its command even in a text input.
    var worksWhileTyping: (Command) -> Bool = { _ in false }

    init(bindings: KeyBindings) {
        self.bindings = bindings
    }

    /// True if the event ran a command and must go no further.
    func handle(_ event: NSEvent, firstResponderIsTextInput: Bool) -> Bool {
        guard let chord = KeyChord(event: event), let command = bindings.command(for: chord),
              let handler = handlers[command], isAvailable(command)
        else { return false }
        // Other keys belong to the text being edited.
        if firstResponderIsTextInput, !chord.modifiers.contains(.command), !Self.functionKeys.contains(chord.key),
           !worksWhileTyping(command) {
            return false
        }
        // ⌫, ⌘Z and the like edit the text, not the files.
        if firstResponderIsTextInput, Self.fileCommands.contains(command) { return false }
        // ⌘↑ is goUp, but in a text input it moves the caret.
        if firstResponderIsTextInput, command == .goUp { return false }
        // Holding Return must not open one folder after another, nor ⌫ trash one file after another.
        if event.isARepeat, Self.oncePerPress.contains(command) { return true }
        handler()
        return true
    }

    private static let functionKeys: Set<String> = ["f5", "f6"]
    private static let fileCommands: Set<Command> = [
        .moveToTrash, .deletePermanently, .rename, .newFolder, .newTextDocument, .duplicate, .undo, .redo,
        .compress, .extract, .mergeInto,
        .copy, .cut, .paste, .pasteMove, .invertSelection, .copyToOtherPane, .moveToOtherPane,
    ]
    private static let oncePerPress: Set<Command> = [
        .openSelection, .moveToTrash, .deletePermanently, .rename, .newFolder, .newTextDocument, .duplicate,
        .compress, .extract, .mergeInto, .copy, .cut, .paste, .pasteMove, .openTerminal, .keepAwake,
        .newTab, .closeTab, .newWindow, .reopenClosed, .openInNewWindow, .switchPane, .copyToOtherPane,
        .moveToOtherPane,
    ]
}

extension KeyChord {
    /// Keys by virtual key code: named keys, and letters and brackets as on a US keyboard, for
    /// layouts that type something else there.
    private static let keysByCode: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b",
        12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 31: "o", 32: "u", 34: "i", 35: "p",
        37: "l", 38: "j", 40: "k", 45: "n", 46: "m", 30: "]", 33: "[", 47: ".",
        36: "return", 76: "return", 48: "tab", 49: "space", 51: "delete", 53: "escape",
        96: "f5", 97: "f6", 120: "f2", 123: "left", 124: "right", 125: "down", 126: "up",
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
        let characters = event.charactersIgnoringModifiers
        guard let key = Self.layoutKey(characters) ?? Self.keysByCode[event.keyCode] ?? characters, !key.isEmpty
        else { return nil }
        self.init(key: key, modifiers: modifiers)
    }
}
