import Foundation

struct ScenarioError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

enum StepAction {
    case waitFor(id: String)
    case assertRowCount(id: String, equals: Int)
    case key(String, mods: [String])
    case click(id: String)
    case clickRow(id: String, title: String)
    case assertHidden(id: String)
    case type(String)
    case assertValue(id: String, matcher: Matcher)
    case assertSelectedName(id: String, matcher: Matcher)
    case assertFocused(id: String)
    case assertEnabled(id: String, equals: Bool)
    case screenshot(name: String)
    case sleep(ms: Int)
    case shell(String)
    case mouseClick(Target)
    case rightClick(Target)
    case openClick(text: String, middle: Bool)
    case drag(from: Target, to: Target, via: Target?, holdMs: Int)
    case chooseMenuItem(String)
    case menuBar([String])
    case assertQuit(Bool)
    case quit
    case assertAppHidden(Bool)
    case assertTitle(id: String, matcher: Matcher)
    case assertColumns(id: String, titles: [String])
    case assertRowName(id: String, index: Int, equals: String)
    case assertRowsInOrder(id: String, titles: [String])
    case assertRow(id: String, title: String, help: String?)
    case assertNoRow(id: String, title: String)
    case screenshotScreen(name: String)
    case relaunch
    case assertTopRow(id: String, equals: String)
    case contextMenu(Target, path: [String])
    case finder(action: FinderAction, path: String, names: [String], target: Target?)
}

enum FinderAction: String {
    case open, select, copy, paste, assertSelection, close, dragIn, dragOut
}

/// Where the mouse goes: an element, one of a table's rows, or one of its column headers.
struct Target {
    let id: String
    let row: String?
    let header: String?

    init(json: Any?) throws {
        guard let json = json as? [String: Any], let id = json["id"] as? String else {
            throw ScenarioError("a mouse target needs \"id\", and may have \"row\" or \"header\"")
        }
        self.id = id
        row = json["row"] as? String
        header = json["header"] as? String
    }
}

enum Matcher {
    case equals(String)
    case contains(String)
}

struct Step {
    let action: StepAction
    /// How long to keep retrying a wait or an assertion.
    let timeoutMs: Int

    static let defaultTimeoutMs = 3000

    init(json: [String: Any]) throws {
        timeoutMs = json["timeoutMs"] as? Int ?? Self.defaultTimeoutMs
        let operations = json.keys.filter { $0 != "timeoutMs" && $0 != "mods" }
        guard operations.count == 1, let name = operations.first, let value = json[name] else {
            throw ScenarioError("a step needs exactly one operation, got \(operations.sorted())")
        }

        func string() throws -> String {
            guard let string = value as? String else { throw ScenarioError("\(name) takes a string") }
            return string
        }
        func field<T>(_ key: String, as _: T.Type = T.self) throws -> T {
            guard let found = (value as? [String: Any])?[key] as? T else {
                throw ScenarioError("\(name) needs \"\(key)\" of type \(T.self)")
            }
            return found
        }

        func fileName() throws -> String {
            let file = try string()
            guard !file.contains("/"), !file.contains("..") else {
                throw ScenarioError("screenshot name \"\(file)\" must not contain \"/\" or \"..\"")
            }
            return file
        }

        /// `{"contains": part}` or `{"equals": whole}`.
        func matcher() throws -> Matcher {
            if let part = (value as? [String: Any])?["contains"] as? String { return .contains(part) }
            return .equals(try field("equals"))
        }

        switch name {
        case "waitFor": action = .waitFor(id: try string())
        case "assertRowCount": action = .assertRowCount(id: try field("id"), equals: try field("equals"))
        case "key": action = .key(try string(), mods: json["mods"] as? [String] ?? [])
        case "click": action = .click(id: try string())
        case "clickRow": action = .clickRow(id: try field("id"), title: try field("title"))
        case "assertHidden": action = .assertHidden(id: try string())
        case "type": action = .type(try string())
        case "assertValue": action = .assertValue(id: try field("id"), matcher: try matcher())
        case "assertSelectedName": action = .assertSelectedName(id: try field("id"), matcher: try matcher())
        case "assertFocused": action = .assertFocused(id: try string())
        case "assertEnabled": action = .assertEnabled(id: try field("id"), equals: try field("equals"))
        case "screenshot": action = .screenshot(name: try fileName())
        // The window's part of the screen, so that an open menu is in the picture.
        case "screenshotScreen": action = .screenshotScreen(name: try fileName())
        case "mouseClick": action = .mouseClick(try Target(json: value))
        // On the text shown: where ⌘-click opens a folder in a tab.
        case "middleClick", "commandClick": action = .openClick(text: try string(), middle: name == "middleClick")
        case "rightClick": action = .rightClick(try Target(json: value))
        case "drag":
            let ends = value as? [String: Any]
            action = .drag(
                from: try Target(json: ends?["from"]), to: try Target(json: ends?["to"]),
                via: try ends?["via"].map { try Target(json: $0) }, holdMs: ends?["holdMs"] as? Int ?? 1500
            )
        // A right-click, then the item at these titles down the menu.
        case "contextMenu": action = .contextMenu(try Target(json: value), path: try field("item"))
        case "finder":
            guard let chosen = FinderAction(rawValue: try field("do")) else {
                throw ScenarioError("finder does not know this \"do\"")
            }
            action = .finder(
                action: chosen, path: try field("path"), names: (value as? [String: Any])?["names"] as? [String] ?? [],
                target: try (value as? [String: Any])?["target"].map { try Target(json: $0) }
            )
        case "menuBar":
            guard let path = value as? [String], path.count > 1 else {
                throw ScenarioError("menuBar takes a menu and the titles down to an item")
            }
            action = .menuBar(path)
        case "assertQuit", "assertAppHidden":
            guard let expected = value as? Bool else { throw ScenarioError("\(name) takes true or false") }
            action = name == "assertQuit" ? .assertQuit(expected) : .assertAppHidden(expected)
        // As the Dock would ask: no window has to take a key.
        case "quit": action = .quit
        case "chooseMenuItem": action = .chooseMenuItem(try string())
        case "assertTitle": action = .assertTitle(id: try field("id"), matcher: try matcher())
        case "assertColumns": action = .assertColumns(id: try field("id"), titles: try field("equals"))
        case "assertRowName":
            action = .assertRowName(id: try field("id"), index: try field("index"), equals: try field("equals"))
        case "assertRowsInOrder":
            action = .assertRowsInOrder(id: try field("id"), titles: try field("titles"))
        case "assertRow":
            action = .assertRow(
                id: try field("id"), title: try field("title"), help: (value as? [String: Any])?["help"] as? String
            )
        // Quits with Command-Q and opens again, without --open.
        case "relaunch": action = .relaunch
        case "assertTopRow": action = .assertTopRow(id: try field("id"), equals: try field("equals"))
        case "assertNoRow": action = .assertNoRow(id: try field("id"), title: try field("title"))
        case "sleepMs":
            guard let ms = value as? Int, ms >= 0 else { throw ScenarioError("sleepMs takes a number of 0 or more") }
            action = .sleep(ms: ms)
        // For setting up what a test needs, such as changing the fixtures.
        case "shell": action = .shell(try string())
        default: throw ScenarioError("unknown step \"\(name)\"")
        }
    }
}

struct Scenario {
    let name: String
    /// Folder passed to the app as `--open`.
    let open: String?
    let steps: [Step]
    /// Added to the app's environment.
    let env: [String: String]
    /// Shell commands run before the app is launched.
    let setup: [String]
    /// Shell commands run after the app has gone, whether or not the scenario passed.
    let cleanup: [String]

    /// `variables` (for example `$FIXTURES`) are substituted in every string of the file.
    static func load(_ url: URL, variables: [String: String]) throws -> Scenario {
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        guard let json = substitute(raw, variables) as? [String: Any],
              let name = json["name"] as? String,
              let steps = json["steps"] as? [[String: Any]]
        else { throw ScenarioError("expected an object with \"name\" and \"steps\"") }

        let parsed = try steps.enumerated().map { index, step in
            do {
                return try Step(json: step)
            } catch {
                throw ScenarioError("step \(index + 1) \(error)")
            }
        }
        return Scenario(
            name: name, open: json["open"] as? String, steps: parsed, env: json["env"] as? [String: String] ?? [:],
            setup: json["setup"] as? [String] ?? [], cleanup: json["cleanup"] as? [String] ?? []
        )
    }

    private static func substitute(_ value: Any, _ variables: [String: String]) -> Any {
        switch value {
        case let string as String:
            variables.reduce(string) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        case let array as [Any]:
            array.map { substitute($0, variables) }
        case let object as [String: Any]:
            object.mapValues { substitute($0, variables) }
        default:
            value
        }
    }
}
