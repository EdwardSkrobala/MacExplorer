/// A user-triggerable action.
public enum Command: String, Sendable, Codable, CaseIterable, CodingKeyRepresentable {
    case goBack, goForward, goUp, openSelection, editAddress, refresh
    case toggleSidebar, toggleHiddenFiles
    case moveToTrash, deletePermanently, rename, newFolder, newTextDocument, duplicate, undo, redo
    case compress, extract, mergeInto
    case copy, cut, paste, pasteMove, invertSelection, openTerminal
    case keepAwake
    case newTab, closeTab, newWindow, nextTab, previousTab
    case goToTab1, goToTab2, goToTab3, goToTab4, goToTab5, goToTab6, goToTab7, goToTab8, goToLastTab
    case reopenClosed, openInNewWindow
    case switchPane, copyToOtherPane, moveToOtherPane
    case quickLook
    // later milestones append cases; never reorder/rename (persisted)
}

public struct KeyModifiers: OptionSet, Sendable, Codable, Hashable {
    /// persisted — never change bit values
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let control = KeyModifiers(rawValue: 1 << 2)
    public static let shift = KeyModifiers(rawValue: 1 << 3)
}

public struct KeyChord: Sendable, Codable, Hashable {
    /// Lowercased character, or named key: "return", "delete", "up", "down", "left", "right",
    /// "f2", "f5", "f6", "space", "escape", "tab", "[", "]", ".".
    public let key: String
    public let modifiers: KeyModifiers

    public init(key: String, modifiers: KeyModifiers = []) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    /// The key named by the character a press types, when that is an ASCII letter or bracket, so
    /// that shortcuts follow the user's layout. Nil otherwise; the key's position then decides.
    public static func layoutKey(_ characters: String?) -> String? {
        guard let characters, characters.count == 1, let character = characters.first,
              character.isASCII, character.isLetter || character == "[" || character == "]"
        else { return nil }
        return characters.lowercased()
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            key: try values.decode(String.self, forKey: .key),
            modifiers: try values.decode(KeyModifiers.self, forKey: .modifiers)
        )
    }
}

/// Which chords trigger which command. A chord belongs to at most one command.
public struct KeyBindings: Sendable, Codable, Equatable {
    private var chords: [Command: [KeyChord]]

    public static let defaults = KeyBindings(chords: [
        .goBack: [KeyChord(key: "left", modifiers: .option), KeyChord(key: "[", modifiers: .command)],
        .goForward: [KeyChord(key: "right", modifiers: .option), KeyChord(key: "]", modifiers: .command)],
        .goUp: [KeyChord(key: "up", modifiers: .option), KeyChord(key: "up", modifiers: .command)],
        .openSelection: [KeyChord(key: "return")],
        .editAddress: [KeyChord(key: "l", modifiers: .command), KeyChord(key: "d", modifiers: .option)],
        .refresh: [KeyChord(key: "f5"), KeyChord(key: "r", modifiers: .command)],
        .toggleSidebar: [KeyChord(key: "s", modifiers: [.control, .command])],
        .toggleHiddenFiles: [KeyChord(key: ".", modifiers: [.command, .shift])],
        .moveToTrash: [KeyChord(key: "delete"), KeyChord(key: "delete", modifiers: .command)],
        .deletePermanently: [
            KeyChord(key: "delete", modifiers: [.option, .command]), KeyChord(key: "delete", modifiers: .shift),
        ],
        .rename: [KeyChord(key: "f2")],
        .newFolder: [KeyChord(key: "n", modifiers: [.shift, .command])],
        .duplicate: [KeyChord(key: "d", modifiers: .command)],
        .undo: [KeyChord(key: "z", modifiers: .command)],
        .redo: [KeyChord(key: "z", modifiers: [.shift, .command])],
        .copy: [KeyChord(key: "c", modifiers: .command)],
        .cut: [KeyChord(key: "x", modifiers: .command)],
        .paste: [KeyChord(key: "v", modifiers: .command)],
        .pasteMove: [KeyChord(key: "v", modifiers: [.option, .command])],
        .invertSelection: [KeyChord(key: "i", modifiers: [.control, .command])],
        .newTab: [KeyChord(key: "t", modifiers: .command)],
        .closeTab: [KeyChord(key: "w", modifiers: .command)],
        .newWindow: [KeyChord(key: "n", modifiers: .command)],
        .nextTab: [KeyChord(key: "tab", modifiers: .control)],
        .previousTab: [KeyChord(key: "tab", modifiers: [.control, .shift])],
        .goToTab1: [KeyChord(key: "1", modifiers: .command)], .goToTab2: [KeyChord(key: "2", modifiers: .command)],
        .goToTab3: [KeyChord(key: "3", modifiers: .command)], .goToTab4: [KeyChord(key: "4", modifiers: .command)],
        .goToTab5: [KeyChord(key: "5", modifiers: .command)], .goToTab6: [KeyChord(key: "6", modifiers: .command)],
        .goToTab7: [KeyChord(key: "7", modifiers: .command)], .goToTab8: [KeyChord(key: "8", modifiers: .command)],
        .goToLastTab: [KeyChord(key: "9", modifiers: .command)],
        .reopenClosed: [KeyChord(key: "t", modifiers: [.command, .shift])],
        .openInNewWindow: [KeyChord(key: "return", modifiers: .option)],
        // Unbound, but listed, so that the defaults equal what decoding them gives.
        .newTextDocument: [], .compress: [], .extract: [], .mergeInto: [],
        .openTerminal: [], .keepAwake: [], .copyToOtherPane: [], .moveToOtherPane: [],
        .switchPane: [KeyChord(key: "f6")],
        .quickLook: [KeyChord(key: "space")],
    ])

    private init(chords: [Command: [KeyChord]]) {
        self.chords = chords
    }

    /// Tolerates saved data from other versions: unknown commands are skipped, missing ones get
    /// their defaults, and a chord claimed twice stays with the first command in `Command` order.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try values.decode([String: [KeyChord]].self, forKey: .chords)
        var taken: Set<KeyChord> = []
        var chords: [Command: [KeyChord]] = [:]
        for command in Command.allCases {
            let wanted = saved[command.rawValue] ?? Self.defaults.chords(for: command)
            chords[command] = wanted.filter { taken.insert($0).inserted }
        }
        self.chords = chords
    }

    public func command(for chord: KeyChord) -> Command? {
        chords.first { $0.value.contains(chord) }?.key
    }

    public func chords(for command: Command) -> [KeyChord] {
        chords[command] ?? []
    }

    /// Replaces the chords of `command`. Returns the commands that lost a chord to it.
    public mutating func set(_ newChords: [KeyChord], for command: Command) -> [Command] {
        var seen: Set<KeyChord> = []
        let newChords = newChords.filter { seen.insert($0).inserted }
        var lost: [Command] = []
        for other in Command.allCases where other != command {
            let kept = self.chords(for: other).filter { !newChords.contains($0) }
            if kept.count != self.chords(for: other).count {
                chords[other] = kept
                lost.append(other)
            }
        }
        chords[command] = newChords
        return lost
    }
}
