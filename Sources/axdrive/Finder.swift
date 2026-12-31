import AppKit
import Foundation

/// Drives Finder, for checking that the clipboard works both ways. It may only touch the folders
/// that the checks may change, so that a mistake cannot reach the user's files.
struct Finder {
    /// build/opsfixtures, with links resolved.
    let root: String

    init(root: URL) {
        self.root = root.resolvingSymlinksInPath().path
    }

    /// `path` with links resolved, if it is the root or inside it.
    private func checked(_ path: String) throws -> String {
        let resolved = URL(filePath: path).standardizedFileURL.resolvingSymlinksInPath().path
        guard !path.contains(".."), resolved == root || resolved.hasPrefix(root + "/") else {
            throw ScenarioError("finder steps may only touch \(root), not \(path)")
        }
        return resolved
    }

    private func checked(_ names: [String], in folder: String) throws -> [String] {
        try names.map { name in
            guard !name.contains("/") else { throw ScenarioError("\"\(name)\" is not a file name") }
            return try checked(folder + "/" + name)
        }
    }

    @discardableResult
    private func script(_ source: String, _ arguments: [String] = []) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", source] + arguments
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ScenarioError("osascript failed (may this program control Finder?)")
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    func open(_ path: String) throws {
        try script("""
        on run argv
            set wanted to POSIX file (item 1 of argv) as alias
            tell application "Finder"
                activate
                make new Finder window to wanted
            end tell
        end run
        """, [try checked(path)])
        usleep(800_000)
    }

    /// Brings Finder forward with a window on `path` in front, and fails unless that is so.
    private func front(_ path: String) throws -> pid_t {
        let folder = try checked(path)
        try script("tell application \"Finder\" to activate")
        usleep(500_000)
        let shown = try script(
            "tell application \"Finder\" to get POSIX path of (target of front Finder window as alias)"
        )
        guard try checked(shown) == folder else { throw ScenarioError("Finder's front window shows \(shown)") }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        guard let finder = NSWorkspace.shared.frontmostApplication,
              finder.bundleIdentifier == "com.apple.finder"
        else { throw ScenarioError("Finder is not in front") }
        return finder.processIdentifier
    }

    func select(_ names: [String], in path: String) throws {
        _ = try front(path)
        try script("""
        on run argv
            set chosen to {}
            repeat with onePath in argv
                set end of chosen to (POSIX file (onePath as text) as alias)
            end repeat
            tell application "Finder" to set selection to chosen
        end run
        """, try checked(names, in: path))
        usleep(500_000)
    }

    func assertSelection(_ names: [String], in path: String) throws {
        let found = try script("""
        tell application "Finder"
            set chosen to selection as alias list
        end tell
        set lines to ""
        repeat with one in chosen
            set lines to lines & POSIX path of one & linefeed
        end repeat
        return lines
        """).split(separator: "\n").map { URL(filePath: String($0)).resolvingSymlinksInPath().path }
        let wanted = try checked(names, in: path)
        guard found.sorted() == wanted.sorted() else {
            throw ScenarioError("Finder has \(found) selected, expected \(wanted)")
        }
    }

    /// Command and `key`, sent to Finder once its front window is known to be on `path`.
    func press(_ key: String, in path: String) throws {
        let pid = try front(path)
        try KeySender(pid: pid).press(key, mods: ["command"])
        usleep(1_000_000)
    }

    /// Puts the Finder window on `path` beside the app's, which ends at x = 1300, and returns it.
    func window(on path: String) throws -> AXClient {
        let pid = try front(path)
        try script("""
        tell application "Finder"
            set current view of front Finder window to list view
            set bounds of front Finder window to {1310, 120, 1725, 820}
        end tell
        """)
        usleep(500_000)
        return AXClient(pid: pid)
    }

    private func finderClient(_ path: String) throws -> (AXClient, pid_t) {
        let shown = try script(
            "tell application \"Finder\" to get POSIX path of (target of front Finder window as alias)"
        )
        guard try checked(shown) == checked(path),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
                  .first?.processIdentifier
        else { throw ScenarioError("Finder's front window shows \(shown)") }
        return (AXClient(pid: pid), pid)
    }

    /// Where the name `name` is in the window on `path`.
    func point(of name: String, in path: String) throws -> CGPoint {
        _ = try checked([name], in: checked(path))
        guard let frame = try finderClient(path).0.frameInMainWindow(ofText: name) else {
            throw ScenarioError("Finder shows no \"\(name)\"")
        }
        return CGPoint(x: frame.minX + min(12, frame.width / 2), y: frame.midY)
    }

    /// Room below the files of the window on `path`.
    func emptyPoint(in path: String) throws -> CGPoint {
        guard let frame = try finderClient(path).0.mainWindow() else { throw ScenarioError("Finder has no window") }
        // Not at the screen's edge, where a drop is not taken.
        let right = min(frame.maxX, CGDisplayBounds(CGMainDisplayID()).maxX)
        return CGPoint(x: right - 150, y: frame.maxY - 80)
    }

    /// Fails unless the window on `path` is what a press at `point` would reach.
    func check(_ point: CGPoint, in path: String) throws {
        let (client, pid) = try finderClient(path)
        guard AXClient.owner(at: point) == pid, client.mainWindow()?.contains(point) == true else {
            throw ScenarioError("Finder's window is not on top at \(Int(point.x)),\(Int(point.y))")
        }
    }

    /// Closes every Finder window on the root or inside it.
    func closeWindows() throws {
        try script("""
        on run argv
            set root to item 1 of argv
            tell application "Finder"
                repeat with i from (count of Finder windows) to 1 by -1
                    try
                        set shown to POSIX path of (target of Finder window i as alias)
                        if shown is (root & "/") or shown starts with (root & "/") then close Finder window i
                    end try
                end repeat
            end tell
        end run
        """, [root])
    }
}
