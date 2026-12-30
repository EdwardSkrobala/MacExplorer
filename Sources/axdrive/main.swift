// Dev-only driver for the UI checks: launches MacExplorer and drives it through accessibility.
import AppKit
import ApplicationServices
import Foundation

let usage = """
usage: axdrive run <scenario.json> --app <MacExplorer.app> --fixtures <dir>
       axdrive check-permissions
"""

/// Exit code when the run cannot start: bad usage or Accessibility not granted.
let cannotRun: Int32 = 2

// MARK: - Permissions

func executablePath(_ pid: pid_t) -> String? {
    var buffer = [UInt8](repeating: 0, count: 4096)
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
}

func parentPID(_ pid: pid_t) -> pid_t? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&query, UInt32(query.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
}

/// Executables of this process's ancestors, nearest first.
func ancestorPaths() -> [String] {
    var paths: [String] = []
    var pid = getppid()
    while pid > 1 {
        if let path = executablePath(pid) { paths.append(path) }
        guard let parent = parentPID(pid) else { break }
        pid = parent
    }
    return paths
}

/// Prints the state of both permissions. Returns whether Accessibility is granted.
func checkPermissions() -> Bool {
    let accessibility = AXIsProcessTrusted()
    let screenRecording = CGPreflightScreenCaptureAccess()
    print("Accessibility:    \(accessibility ? "granted" : "NOT granted")")
    print("Screen Recording: \(screenRecording ? "granted" : "NOT granted")")
    guard !accessibility || !screenRecording else { return true }

    // macOS attributes the grant to whatever started us, looking past shells and build tools.
    let wrappers: Set = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "login", "env",
                         "make", "gnumake", "swift", "swift-run", "swift-package", "xcrun"]
    let ancestors = ancestorPaths()
    let parent = ancestors.first { !wrappers.contains(URL(filePath: $0).lastPathComponent) }
    print("""

    To grant: System Settings > Privacy & Security > Accessibility (and Screen & System Audio Recording),
    add and enable the program below, then quit and reopen it.
      \(parent ?? "the terminal or editor you run this from")
    """)
    // The outermost app bundle among the ancestors is usually what System Settings lists.
    if let path = ancestors.last(where: { $0.contains(".app/") }), let end = path.range(of: ".app/") {
        print("If it is already enabled or has no effect, grant the app that contains it:")
        print("  \(path[..<end.lowerBound]).app")
    }
    return accessibility
}

// MARK: - Running a scenario

extension Matcher {
    /// What is wrong with `value`, which `subject` names, or nil.
    func complaint(_ subject: String, _ value: String?) -> String? {
        let shown = value.map { "\"\($0)\"" } ?? "none"
        switch self {
        case .equals(let expected):
            return value == expected ? nil : "\(subject) is \(shown), expected \"\(expected)\""
        case .contains(let part):
            return value?.contains(part) == true ? nil : "\(subject) is \(shown), expected it to contain \"\(part)\""
        }
    }
}

/// Retries `probe` until it returns nil (success) or time runs out; then throws its last complaint.
func eventually(_ timeoutMs: Int, _ probe: (_ deadline: Date) -> String?) throws {
    let deadline = Date(timeIntervalSinceNow: Double(timeoutMs) / 1000)
    while let complaint = probe(deadline) {
        if Date() >= deadline { throw ScenarioError(complaint) }
        usleep(50_000)
    }
}

func windowID(of pid: pid_t) -> CGWindowID? {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    let own = (windows as? [[String: Any]] ?? []).first {
        $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0
    }
    return own?[kCGWindowNumber as String] as? CGWindowID
}

func screenshot(of pid: pid_t, to file: URL) throws {
    guard let window = windowID(of: pid) else { throw ScenarioError("no window to capture") }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: file)
    let capture = try Process.run(
        URL(filePath: "/usr/sbin/screencapture"),
        arguments: ["-x", "-o", "-l", String(window), file.path]
    )
    capture.waitUntilExit()
    guard capture.terminationStatus == 0, FileManager.default.fileExists(atPath: file.path) else {
        throw ScenarioError("screencapture failed (is Screen Recording granted?)")
    }
}

struct Runner {
    let process: Process
    let client: AXClient
    let keys: KeySender
    let screens: URL

    init(process: Process, screens: URL) {
        self.process = process
        self.screens = screens
        client = AXClient(pid: process.processIdentifier)
        keys = KeySender(pid: process.processIdentifier)
    }

    func waitForWindow() throws {
        try eventually(10_000) { _ in client.hasWindow ? nil : "no window appeared" }
        try activate()
        usleep(300_000)
    }

    /// Keys only reach the first responder of the active app.
    func activate() throws {
        func waitUntilActive() throws {
            try eventually(2000) { _ in client.isActive ? nil : "could not activate app" }
        }
        if client.requestActivation(), (try? waitUntilActive()) != nil { return }
        NSRunningApplication(processIdentifier: process.processIdentifier)?.activate()
        try waitUntilActive()
    }

    func perform(_ step: Step) throws {
        guard process.isRunning else { throw ScenarioError("the app is no longer running") }

        /// Retries `check` on the element with `id`; it returns what is wrong, or nil.
        func expect(_ id: String, _ check: (AXUIElement) -> String?) throws {
            // A later lookup that fails must not hide what was wrong with the element found before.
            var complaint: String?
            try eventually(step.timeoutMs) { deadline in
                guard let element = client.find(id, deadline: deadline) else {
                    return complaint ?? "no element \"\(id)\""
                }
                complaint = check(element)
                return complaint
            }
        }
        /// Lets the app react, so that the next "unchanged" assertion means something.
        func settle() { usleep(200_000) }

        switch step.action {
        case .waitFor(let id):
            try expect(id) { _ in nil }
        case .assertRowCount(let id, let expected):
            try expect(id) {
                let count = client.rowCount($0)
                return count == expected ? nil : "\(id) has \(count.map(String.init) ?? "no") rows, expected \(expected)"
            }
        case .key(let name, let mods):
            try keys.press(name, mods: mods)
            settle()
        case .click(let id):
            // Only the lookup is retried: a second press could undo the first.
            var target: AXUIElement?
            try expect(id) {
                target = $0
                return nil
            }
            guard let target, client.press(target) else { throw ScenarioError("cannot press \(id)") }
            settle()
        case .clickRow(let id, let title):
            var target: AXUIElement?
            try expect(id) {
                target = client.row(titled: title, in: $0)
                return target == nil ? "\(id) has no row \"\(title)\"" : nil
            }
            guard let target, client.select(target) else { throw ScenarioError("cannot select \(title) in \(id)") }
            settle()
        case .assertHidden(let id):
            try eventually(step.timeoutMs) { deadline in
                guard let element = client.find(id, deadline: deadline), !client.isHidden(element) else { return nil }
                return "\(id) is still shown"
            }
        case .type(let text):
            try keys.type(text)
            settle()
        case .assertValue(let id, let matcher):
            try expect(id) { matcher.complaint(id, client.value($0)) }
        case .assertSelectedName(let id, let matcher):
            try expect(id) { matcher.complaint("selected row of \(id)", client.selectedName($0)) }
        case .assertFocused(let id):
            try eventually(step.timeoutMs) { _ in
                let focused = client.focusedIdentifier()
                return focused == id ? nil : "focus is on \(focused ?? "an unidentified element"), expected \(id)"
            }
        case .assertEnabled(let id, let expected):
            try expect(id) {
                guard let enabled = client.isEnabled($0) else { return "\(id) has no AXEnabled" }
                return enabled == expected ? nil : "\(id) is \(enabled ? "enabled" : "disabled")"
            }
        case .screenshot(let name):
            usleep(300_000)
            try screenshot(of: process.processIdentifier, to: screens.appending(path: "\(name).png"))
        case .sleep(let ms):
            usleep(useconds_t(ms) * 1000)
        case .shell(let command):
            let shell = try Process.run(URL(filePath: "/bin/sh"), arguments: ["-c", command])
            shell.waitUntilExit()
            guard shell.terminationStatus == 0 else {
                throw ScenarioError("shell command failed with status \(shell.terminationStatus): \(command)")
            }
        }
    }
}

func terminate(_ process: Process) {
    guard process.isRunning else { return }
    process.terminate()
    let deadline = Date(timeIntervalSinceNow: 2)
    while process.isRunning, Date() < deadline { usleep(20_000) }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
}

/// Returns whether the scenario passed; prints the PASS or FAIL line.
func run(scenarioFile: URL, app: URL, fixtures: URL) -> Bool {
    var name = scenarioFile.deletingPathExtension().lastPathComponent
    var stepNumber = 0
    do {
        let scenario = try Scenario.load(
            scenarioFile,
            variables: ["$FIXTURES": fixtures.path, "$HOME": NSHomeDirectory()]
        )
        name = scenario.name

        let process = Process()
        process.executableURL = app.appending(path: "Contents/MacOS/Explorer")
        process.arguments = scenario.open.map { ["--open", $0] } ?? []
        process.environment = ProcessInfo.processInfo.environment.merging(["EXPLORER_UI_TEST": "1"]) { $1 }
        try process.run()
        defer { terminate(process) }

        // Do not leave the app behind if the run is interrupted.
        let pid = process.processIdentifier
        let interrupts = [SIGINT, SIGTERM, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { @Sendable in
                kill(pid, SIGKILL)
                exit(128 + number)
            }
            source.resume()
            return source
        }
        defer { interrupts.forEach { $0.cancel() } }

        let runner = Runner(process: process, screens: app.deletingLastPathComponent().appending(path: "screens"))
        try runner.waitForWindow()
        for step in scenario.steps {
            stepNumber += 1
            try runner.perform(step)
        }
        print("PASS \(name)")
        return true
    } catch {
        let place = stepNumber > 0 ? "step \(stepNumber) " : ""
        print("FAIL \(name): \(place)\(error)")
        return false
    }
}

// MARK: - Command line

func option(_ flag: String, in arguments: [String]) -> URL? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return URL(filePath: arguments[index + 1]).standardizedFileURL
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "check-permissions":
    exit(checkPermissions() ? 0 : cannotRun)
case "run":
    guard arguments.count >= 2,
          let app = option("--app", in: arguments),
          let fixtures = option("--fixtures", in: arguments)
    else { break }
    guard AXIsProcessTrusted() else {
        _ = checkPermissions()
        exit(cannotRun)
    }
    let passed = run(scenarioFile: URL(filePath: arguments[1]), app: app, fixtures: fixtures)
    exit(passed ? 0 : 1)
default:
    break
}
print(usage)
exit(cannotRun)
