import Foundation
import Testing
import ExplorerCore

private func chord(_ key: String, _ modifiers: KeyModifiers = []) -> KeyChord {
    KeyChord(key: key, modifiers: modifiers)
}

private let specDefaults: [(KeyChord, Command)] = [
    (chord("left", .option), .goBack), (chord("[", .command), .goBack),
    (chord("right", .option), .goForward), (chord("]", .command), .goForward),
    (chord("up", .option), .goUp), (chord("up", .command), .goUp),
    (chord("return"), .openSelection),
    (chord("l", .command), .editAddress), (chord("d", .option), .editAddress),
    (chord("f5"), .refresh), (chord("r", .command), .refresh),
    (chord("s", [.control, .command]), .toggleSidebar),
    (chord(".", [.command, .shift]), .toggleHiddenFiles),
    (chord("delete"), .moveToTrash), (chord("delete", .command), .moveToTrash),
    (chord("delete", [.option, .command]), .deletePermanently), (chord("delete", .shift), .deletePermanently),
    (chord("f2"), .rename), (chord("n", [.shift, .command]), .newFolder), (chord("d", .command), .duplicate),
    (chord("z", .command), .undo), (chord("z", [.shift, .command]), .redo),
    (chord("c", .command), .copy), (chord("x", .command), .cut), (chord("v", .command), .paste),
    (chord("v", [.option, .command]), .pasteMove), (chord("i", [.control, .command]), .invertSelection),
    (chord("t", .command), .newTab), (chord("w", .command), .closeTab), (chord("n", .command), .newWindow),
    (chord("tab", .control), .nextTab), (chord("tab", [.control, .shift]), .previousTab),
    (chord("9", .command), .goToLastTab), (chord("t", [.command, .shift]), .reopenClosed),
    (chord("return", .option), .openInNewWindow), (chord("f6"), .switchPane),
    (chord("space"), .quickLook),
    (chord("1", .command), .goToTab1),
    (chord("2", .command), .goToTab2),
    (chord("3", .command), .goToTab3),
    (chord("4", .command), .goToTab4),
    (chord("5", .command), .goToTab5),
    (chord("6", .command), .goToTab6),
    (chord("7", .command), .goToTab7),
    (chord("8", .command), .goToTab8),
]

@Suite struct KeyBindingsTests {
    @Test func defaultsMatchSpec() {
        for (chord, command) in specDefaults {
            #expect(KeyBindings.defaults.command(for: chord) == command, "\(chord)")
        }
        let total = Command.allCases.reduce(0) { $0 + KeyBindings.defaults.chords(for: $1).count }
        #expect(total == specDefaults.count)
    }

    @Test func newDefaultsBound() {
        #expect(KeyBindings.defaults.chords(for: .toggleSidebar) == [chord("s", [.control, .command])])
        #expect(KeyBindings.defaults.chords(for: .toggleHiddenFiles) == [chord(".", [.command, .shift])])
        // Persisted by name and matched in this order.
        #expect(Command.allCases == [
            .goBack, .goForward, .goUp, .openSelection, .editAddress, .refresh, .toggleSidebar, .toggleHiddenFiles,
            .moveToTrash, .deletePermanently, .rename, .newFolder, .newTextDocument, .duplicate, .undo, .redo,
            .compress, .extract, .mergeInto, .copy, .cut, .paste, .pasteMove, .invertSelection, .openTerminal,
            .keepAwake, .newTab, .closeTab, .newWindow, .nextTab, .previousTab, .goToTab1, .goToTab2, .goToTab3,
            .goToTab4, .goToTab5, .goToTab6, .goToTab7, .goToTab8, .goToLastTab, .reopenClosed, .openInNewWindow,
            .switchPane, .copyToOtherPane, .moveToOtherPane, .quickLook,
        ])
        #expect(KeyBindings.defaults.chords(for: .newTextDocument) == [])
        #expect(KeyBindings.defaults.chords(for: .quickLook) == [chord("space")])
    }

    @Test func savedBindingsWithoutNewCommandsGetDefaults() throws {
        let old = ["goBack", "goForward", "goUp", "openSelection", "editAddress", "refresh"]
        let bindings = try decode(Dictionary(uniqueKeysWithValues: old.map { ($0, [Any]()) }))

        #expect(bindings.chords(for: .toggleSidebar) == KeyBindings.defaults.chords(for: .toggleSidebar))
        #expect(bindings.chords(for: .toggleHiddenFiles) == KeyBindings.defaults.chords(for: .toggleHiddenFiles))
    }

    @Test func deleteKeyNotBack() {
        #expect(KeyBindings.defaults.command(for: chord("delete")) != .goBack)
    }

    @Test func keyIsLowercased() {
        #expect(chord("L", .command) == chord("l", .command))
    }

    @Test func conflictReassigns() {
        var bindings = KeyBindings.defaults

        let lost = bindings.set([chord("r", .command)], for: .goUp)

        #expect(lost == [.refresh])
        #expect(bindings.command(for: chord("r", .command)) == .goUp)
        #expect(bindings.chords(for: .refresh) == [chord("f5")])
        #expect(bindings.chords(for: .goUp) == [chord("r", .command)])
    }

    @Test func settingOwnChordsLosesNothing() {
        var bindings = KeyBindings.defaults

        #expect(bindings.set(bindings.chords(for: .refresh), for: .refresh).isEmpty)
        #expect(bindings == KeyBindings.defaults)
    }

    @Test func decodingSkipsUnknownCommands() throws {
        let bindings = try decode(["launchRockets": [["key": "y", "modifiers": 1]], "goUp": [["key": "u", "modifiers": 1]]])

        #expect(bindings.chords(for: .goUp) == [chord("u", .command)])
        #expect(bindings.command(for: chord("y", .command)) == nil)
    }

    @Test func decodingFillsMissingCommandsWithDefaults() throws {
        let bindings = try decode(["goUp": [], "refresh": [["key": "f2", "modifiers": 0]], "rename": []])

        #expect(bindings.chords(for: .goUp) == [])
        #expect(bindings.chords(for: .refresh) == [chord("f2")])
        #expect(bindings.chords(for: .goBack) == KeyBindings.defaults.chords(for: .goBack))
        #expect(bindings.chords(for: .openSelection) == KeyBindings.defaults.chords(for: .openSelection))
    }

    @Test func decodingGivesEachChordToTheFirstCommand() throws {
        let x: [String: Any] = ["key": "x", "modifiers": 0]
        let bindings = try decode(["refresh": [x], "goForward": [x, x]])

        #expect(bindings.chords(for: .goForward) == [chord("x")])
        #expect(bindings.chords(for: .refresh) == [])
    }

    @Test func setDedupesItsInput() {
        var bindings = KeyBindings.defaults

        _ = bindings.set([chord("x"), chord("y"), chord("X")], for: .goUp)

        #expect(bindings.chords(for: .goUp) == [chord("x"), chord("y")])
    }

    private func decode(_ chords: [String: Any]) throws -> KeyBindings {
        let data = try JSONSerialization.data(withJSONObject: ["chords": chords])
        return try JSONDecoder().decode(KeyBindings.self, from: data)
    }

    @Test func codableRoundTrip() throws {
        var bindings = KeyBindings.defaults
        _ = bindings.set([chord("delete"), chord("delete", [.command, .shift, .control])], for: .goBack)
        _ = bindings.set([], for: .refresh)

        let data = try JSONEncoder().encode(bindings)

        #expect(try JSONDecoder().decode(KeyBindings.self, from: data) == bindings)
        // Commands are object keys, so a saved file stays readable and order independent.
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let chords = try #require(json["chords"] as? [String: Any])
        #expect(Set(chords.keys) == Set(Command.allCases.map(\.rawValue)))
    }
}

@Test func layoutKeyFollowsLettersAndBrackets() {
    #expect(KeyChord.layoutKey("l") == "l")
    #expect(KeyChord.layoutKey("D") == "d")
    #expect(KeyChord.layoutKey("[") == "[")
    #expect(KeyChord.layoutKey("]") == "]")
}

@Test func layoutKeyLeavesOtherCharactersToTheKeyCode() {
    for characters in ["∂", "д", "é", "1", "\r", "\u{F700}", "{", "", "ab"] {
        #expect(KeyChord.layoutKey(characters) == nil, "\(characters)")
    }
    #expect(KeyChord.layoutKey(nil) == nil)
}
