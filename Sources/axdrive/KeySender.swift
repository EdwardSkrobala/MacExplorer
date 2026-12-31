import CoreGraphics
import Foundation

/// Posts keyboard events straight to one process. Key codes are those of the US layout.
struct KeySender {
    let pid: pid_t

    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35,
        "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "]": 30, "[": 33, "=": 24, "-": 27, "'": 39, ";": 41, "\\": 42, ",": 43, "/": 44, ".": 47, "`": 50,
        "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "f2": 120, "f5": 96, "f6": 97,
    ]

    /// Characters typed as Shift plus another key.
    private static let shifted: [Character: String] = ["_": "-", "~": "`"]

    private static let modifierFlags: [String: CGEventFlags] = [
        "command": .maskCommand, "option": .maskAlternate, "control": .maskControl, "shift": .maskShift,
    ]

    /// `name` and `mods` follow `KeyChord` in ExplorerCore.
    func press(_ name: String, mods: [String]) throws {
        let key = name.lowercased()
        guard let code = Self.keyCodes[key] else { throw ScenarioError("unknown key \"\(name)\"") }
        var flags: CGEventFlags = []
        for mod in mods {
            guard let flag = Self.modifierFlags[mod] else { throw ScenarioError("unknown modifier \"\(mod)\"") }
            flags.insert(flag)
        }
        // Hardware sets these on arrow and function keys.
        if ["left", "right", "up", "down"].contains(key) { flags.formUnion([.maskNumericPad, .maskSecondaryFn]) }
        if ["f2", "f5", "f6"].contains(key) { flags.insert(.maskSecondaryFn) }
        try post(code: code, flags: flags, text: nil)
    }

    func type(_ text: String) throws {
        for character in text {
            if character.isNewline {
                try press("return", mods: [])
                continue
            }
            let base = Self.shifted[character]
            let name = character == " " ? "space" : base ?? character.lowercased()
            // Other characters have no known key; the unicode string alone carries them.
            let code = Self.keyCodes[name] ?? 0
            let shift = base != nil || character.isUppercase
            try post(code: code, flags: shift ? .maskShift : [], text: String(character))
        }
    }

    private func post(code: CGKeyCode, flags: CGEventFlags, text: String?) throws {
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: keyDown) else {
                throw ScenarioError("cannot create a keyboard event")
            }
            event.flags = flags
            if let text {
                let units = Array(text.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            event.postToPid(pid)
            usleep(10_000)
        }
    }
}
