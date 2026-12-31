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
    try capture(["-o", "-l", String(window)], to: file)
}

func capture(_ what: [String], to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: file)
    let capture = try Process.run(
        URL(filePath: "/usr/sbin/screencapture"),
        arguments: ["-x"] + what + [file.path]
    )
    capture.waitUntilExit()
    guard capture.terminationStatus == 0, FileManager.default.fileExists(atPath: file.path) else {
        throw ScenarioError("screencapture failed (is Screen Recording granted?)")
    }
}

func runShell(_ command: String) throws {
    let shell = try Process.run(URL(filePath: "/bin/sh"), arguments: ["-c", command])
    shell.waitUntilExit()
    guard shell.terminationStatus == 0 else {
        throw ScenarioError("shell command failed with status \(shell.terminationStatus): \(command)")
    }
}

struct Runner {
    let process: Process
    let client: AXClient
    let keys: KeySender
    let screens: URL
    let finder: Finder

    init(process: Process, screens: URL, finder: Finder) {
        self.process = process
        self.screens = screens
        self.finder = finder
        client = AXClient(pid: process.processIdentifier)
        keys = KeySender(pid: process.processIdentifier)
    }

    static func launch(_ app: URL, arguments: [String], env: [String: String]) throws -> Process {
        let process = Process()
        process.executableURL = app.appending(path: "Contents/MacOS/Explorer")
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        try process.run()
        return process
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

    /// Focus lost since the launch would send keys and clicks elsewhere.
    func stayActive() throws {
        if !client.isActive { try activate() }
    }

    /// Where on screen `target` is, once it is there.
    private func point(of target: Target, timeoutMs: Int) throws -> CGPoint {
        var point: CGPoint?
        try eventually(timeoutMs) { deadline in
            guard let element = client.find(target.id, deadline: deadline) else { return "no element \"\(target.id)\"" }
            if let row = target.row {
                point = client.row(titled: row, in: element).flatMap(client.rowPoint)
                return point == nil ? "\(target.id) has no row \"\(row)\"" : nil
            }
            var aim = element
            if let title = target.header {
                guard let header = client.headers(element).first(where: { client.title($0) == title }) else {
                    return "\(target.id) has no column \"\(title)\""
                }
                aim = header
            }
            point = client.frame(aim).map { CGPoint(x: $0.midX, y: $0.midY) }
            return point == nil ? "\(target.id) has no frame" : nil
        }
        return point!
    }

    /// Every right-click here is for a context menu, and now and then one opens none.
    private func openContextMenu(on target: Target, timeoutMs: Int) throws {
        for attempt in 1...3 {
            let at = try point(of: target, timeoutMs: timeoutMs)
            try checkMouse(at: at)
            try MouseSender.click(at, right: true)
            if (try? eventually(1500) { _ in client.hasOpenMenu ? nil : "no menu" }) != nil { return }
            guard attempt < 3 else { break }
            print("note: no menu after a right-click on \(target.id), trying again")
        }
        throw ScenarioError("no context menu opened on \(target.id)")
    }

    /// The mouse is the real one: it must not click into anything but the app under test.
    private func checkMouse(at points: CGPoint...) throws {
        try stayActive()
        for point in points {
            try eventually(5000) { _ in
                let owner = AXClient.owner(at: point)
                if client.isActive, owner == process.processIdentifier { return nil }
                let name = owner.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName }
                return "the app is not on top at \(Int(point.x)),\(Int(point.y)): "
                    + "active \(client.isActive), on top is \(name ?? "unknown")"
            }
        }
    }

    func perform(_ step: Step) throws {
        // Once the app has quit, what it left behind can still be looked at.
        switch step.action {
        case .shell, .sleep, .assertQuit: break
        default:
            guard process.isRunning else { throw ScenarioError("the app is no longer running") }
        }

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
            try stayActive()
            try keys.press(name, mods: mods)
            settle()
        case .click(let id):
            // Only the lookup is retried: a second press could undo the first.
            var target: AXUIElement?
            try expect(id) {
                target = $0
                return nil
            }
            try stayActive()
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
            try stayActive()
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
        case .mouseClick(let target):
            let at = try point(of: target, timeoutMs: step.timeoutMs)
            try checkMouse(at: at)
            try MouseSender.click(at)
            settle()
        case .openClick(let text, let middle):
            var found: CGRect?
            try eventually(step.timeoutMs) { _ in
                found = client.frameInMainWindow(ofText: text)
                return found == nil ? "no \"\(text)\" to click" : nil
            }
            guard let found else { return }
            let at = CGPoint(x: found.minX + 8, y: found.midY)
            try checkMouse(at: at)
            try MouseSender.openClick(at, middle: middle)
            settle()
        case .rightClick(let target):
            try openContextMenu(on: target, timeoutMs: step.timeoutMs)
        case .contextMenu(let target, let path):
            try openContextMenu(on: target, timeoutMs: step.timeoutMs)
            var item: AXUIElement?
            try eventually(step.timeoutMs) { _ in
                item = client.contextMenuItem(path)
                guard let item else { return "the context menu has no \(path.joined(separator: " > "))" }
                return client.isEnabled(item) == false ? "\(path.joined(separator: " > ")) is disabled" : nil
            }
            guard let item, client.press(item) else { throw ScenarioError("cannot choose \(path)") }
            usleep(800_000)
            guard !client.hasOpenMenu else { throw ScenarioError("the menu is still open after \(path)") }
        case .finder(let action, let path, let names, let target):
            switch action {
            case .dragIn, .dragOut:
                guard let target else { throw ScenarioError("a finder drag needs a \"target\" in the app") }
                let inApp = try point(of: target, timeoutMs: step.timeoutMs)
                // The app on top, so that only the pressed Finder window comes forward.
                _ = try finder.window(on: path)
                try activate()
                usleep(500_000)
                if action == .dragIn {
                    let file = try finder.point(of: names.first ?? "", in: path)
                    try checkMouse(at: inApp)
                    try finder.check(file, in: path)
                    try MouseSender.drag(from: file, via: inApp, holdMs: 500, to: inApp)
                } else {
                    // Finder does not always take a synthetic drag's drop, so it is tried again
                    // for as long as the dragged row is still there.
                    for attempt in 1...5 {
                        guard let from = try? point(of: target, timeoutMs: 500) else { break }
                        try activate()
                        usleep(500_000)
                        let room = try finder.emptyPoint(in: path)
                        // Both ends are checked: a drop anywhere else would move the file there.
                        try checkMouse(at: from)
                        try finder.check(room, in: path)
                        if attempt > 1 { print("note: Finder did not take the drop, trying again") }
                        try MouseSender.drag(from: from, via: CGPoint(x: room.x, y: room.y - 120), holdMs: 800, to: room)
                        usleep(2_000_000)
                    }
                }
                usleep(800_000)
            case .open: try finder.open(path)
            case .select: try finder.select(names, in: path)
            case .copy: try finder.press("c", in: path)
            case .paste: try finder.press("v", in: path)
            case .assertSelection: try finder.assertSelection(names, in: path)
            case .close: try finder.closeWindows()
            }
        case .drag(let from, let to, let via, let holdMs):
            let start = try point(of: from, timeoutMs: step.timeoutMs)
            let end = try point(of: to, timeoutMs: step.timeoutMs)
            let rest = try via.map { try point(of: $0, timeoutMs: step.timeoutMs) }
            try checkMouse(at: start, end)
            if let rest { try checkMouse(at: rest) }
            try MouseSender.drag(from: start, via: rest, holdMs: holdMs, to: end)
            // The drop is animated, and the views it changes are read off the main thread.
            usleep(800_000)
        case .chooseMenuItem(let title):
            var item: AXUIElement?
            try eventually(step.timeoutMs) { _ in
                item = client.menuItem(titled: title)
                return item == nil ? "no menu item \"\(title)\"" : nil
            }
            guard let item, client.press(item) else { throw ScenarioError("cannot choose \(title)") }
            // A menu fades out, and another cannot open until it has.
            usleep(800_000)
        case .menuBar(let path):
            try stayActive()
            var item: AXUIElement?
            // Pressing a disabled item does nothing, without saying so.
            try eventually(step.timeoutMs) { _ in
                item = client.menuBarItem(path)
                guard let item else { return "the menu bar has no \(path.joined(separator: " > "))" }
                return client.isEnabled(item) == false ? "\(path.joined(separator: " > ")) is disabled" : nil
            }
            guard let item, client.press(item) else { throw ScenarioError("cannot choose \(path)") }
            settle()
        case .quit:
            guard NSRunningApplication(processIdentifier: process.processIdentifier)?.terminate() == true else {
                throw ScenarioError("cannot ask the app to quit")
            }
            settle()
        case .assertQuit(let expected):
            if expected {
                try eventually(step.timeoutMs) { _ in process.isRunning ? "the app did not quit" : nil }
            } else {
                usleep(1_000_000)
                guard process.isRunning else { throw ScenarioError("the app has quit") }
            }
        case .assertAppHidden(let expected):
            try eventually(step.timeoutMs) { _ in
                // A run loop turn, or NSRunningApplication keeps answering with what it first saw.
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
                let hidden = NSRunningApplication(processIdentifier: process.processIdentifier)?.isHidden
                return hidden == expected ? nil : "the app is \(hidden == true ? "" : "not ")hidden"
            }
        case .assertTitle(let id, let matcher):
            try expect(id) { matcher.complaint("title of \(id)", client.title($0)) }
        case .assertColumns(let id, let titles):
            try expect(id) {
                let shown = client.headers($0).compactMap(client.title)
                return shown == titles ? nil : "columns of \(id) are \(shown), expected \(titles)"
            }
        case .assertRowName(let id, let index, let expected):
            try expect(id) {
                let names = client.rowNames($0)
                let found = names.indices.contains(index) ? names[index] : nil
                return found == expected ? nil : "row \(index) of \(id) is \(found ?? "missing"), expected \(expected)"
            }
        case .relaunch:
            preconditionFailure("handled by run(scenarioFile:app:fixtures:)")
        case .assertTopRow(let id, let expected):
            try expect(id) {
                let found = client.topRowName($0)
                return found == expected ? nil : "top row of \(id) is \(found ?? "missing"), expected \(expected)"
            }
        case .assertRowsInOrder(let id, let titles):
            try expect(id) {
                let names = client.rowNames($0)
                let found = names.indices.contains { names[$0...].starts(with: titles) }
                return found ? nil : "rows of \(id) are \(names), expected \(titles) together"
            }
        case .assertRow(let id, let title, let help):
            try expect(id) {
                guard let row = client.row(titled: title, in: $0) else { return "\(id) has no row \"\(title)\"" }
                guard let help else { return nil }
                return client.hasHelp(help, row) ? nil : "row \"\(title)\" has no help \"\(help)\""
            }
        case .assertNoRow(let id, let title):
            try expect(id) {
                client.row(titled: title, in: $0) == nil ? nil : "\(id) still has a row \"\(title)\""
            }
        case .screenshotScreen(let name):
            usleep(500_000)
            guard let frame = client.windowFrame else { throw ScenarioError("no window to capture") }
            try capture(
                ["-R", "\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))"],
                to: screens.appending(path: "\(name).png")
            )
        case .screenshot(let name):
            usleep(300_000)
            try screenshot(of: process.processIdentifier, to: screens.appending(path: "\(name).png"))
        case .sleep(let ms):
            usleep(useconds_t(ms) * 1000)
        case .shell(let command):
            try runShell(command)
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
            variables: [
                // The breadcrumb of build/opsfixtures.
                "$OPSSEGMENT": String(fixtures.deletingLastPathComponent().pathComponents.count),
                "$FIXTURES": fixtures.path, "$HOME": NSHomeDirectory(),
                "$BUILD": fixtures.deletingLastPathComponent().path,
            ]
        )
        name = scenario.name
        // Registered first, so that it runs after the app has gone.
        defer {
            for command in scenario.cleanup {
                do { try runShell(command) } catch { print("cleanup of \(name): \(error)") }
            }
        }
        for command in scenario.setup { try runShell(command) }
        // Whatever happens, no window that a finder step opened is left behind.
        let finder = Finder(root: fixtures.deletingLastPathComponent().appending(path: "opsfixtures"))
        let usesFinder = scenario.steps.contains { if case .finder = $0.action { true } else { false } }
        defer {
            if usesFinder {
                do { try finder.closeWindows() } catch { print("cleanup of \(name): \(error)") }
            }
        }

        let env = scenario.env.merging(["EXPLORER_UI_TEST": "1"]) { $1 }
        let screens = app.deletingLastPathComponent().appending(path: "screens")
        var process = try Runner.launch(app, arguments: scenario.open.map { ["--open", $0] } ?? [], env: env)
        defer { terminate(process) }

        // Do not leave the app behind if the run is interrupted.
        func killOnInterrupt(_ pid: pid_t) -> [any DispatchSourceSignal] {
            [SIGINT, SIGTERM, SIGHUP].map { number in
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
                source.setEventHandler { @Sendable in
                    kill(pid, SIGKILL)
                    exit(128 + number)
                }
                source.resume()
                return source
            }
        }
        var interrupts = killOnInterrupt(process.processIdentifier)
        defer { interrupts.forEach { $0.cancel() } }

        var runner = Runner(process: process, screens: screens, finder: finder)
        try runner.waitForWindow()
        for step in scenario.steps {
            stepNumber += 1
            guard case .relaunch = step.action else {
                try runner.perform(step)
                continue
            }
            try runner.stayActive()
            try runner.keys.press("q", mods: ["command"])
            try eventually(5000) { _ in process.isRunning ? "the app did not quit" : nil }
            process = try Runner.launch(app, arguments: [], env: env)
            interrupts.forEach { $0.cancel() }
            interrupts = killOnInterrupt(process.processIdentifier)
            runner = Runner(process: process, screens: screens, finder: finder)
            try runner.waitForWindow()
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
