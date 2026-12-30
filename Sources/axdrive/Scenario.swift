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
        case "screenshot":
            let file = try string()
            guard !file.contains("/"), !file.contains("..") else {
                throw ScenarioError("screenshot name \"\(file)\" must not contain \"/\" or \"..\"")
            }
            action = .screenshot(name: file)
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
        return Scenario(name: name, open: json["open"] as? String, steps: parsed)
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
