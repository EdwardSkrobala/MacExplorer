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
]

@Suite struct KeyBindingsTests {
    @Test func defaultsMatchSpec() {
        for (chord, command) in specDefaults {
            #expect(KeyBindings.defaults.command(for: chord) == command, "\(chord)")
        }
        let total = Command.allCases.reduce(0) { $0 + KeyBindings.defaults.chords(for: $1).count }
        #expect(total == specDefaults.count)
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
