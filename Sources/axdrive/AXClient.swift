import ApplicationServices
import Foundation

/// Reads and presses the accessibility elements of one running app.
struct AXClient {
    let app: AXUIElement
    private static let minimumSearch: TimeInterval = 0.5

    init(pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        // On the system-wide element this is the default for every element read from the app.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 2)
        AXUIElementSetMessagingTimeout(app, 2)
    }

    var hasWindow: Bool { !elements(app, kAXWindowsAttribute).isEmpty }

    /// Asks the app to come to the front; `isActive` tells whether it has.
    func requestActivation() -> Bool {
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
    }

    var isActive: Bool {
        attribute(app, kAXFrontmostAttribute) as? Bool == true && element(app, kAXFocusedWindowAttribute) != nil
    }

    /// Breadth first through the windows, so shallow controls are found before table cells.
    /// Gives up at `deadline`, so that a miss in a large tree does not overrun the step's timeout;
    /// but every search gets at least `minimumSearch`, so the last retry can still find something.
    func find(_ identifier: String, deadline: Date) -> AXUIElement? {
        let deadline = max(deadline, Date(timeIntervalSinceNow: Self.minimumSearch))
        var queue = elements(app, kAXWindowsAttribute)
        var next = 0
        while next < queue.count, next < 20_000, next == 0 || Date() < deadline {
            let element = queue[next]
            next += 1
            if self.identifier(element) == identifier { return element }
            queue += elements(element, kAXChildrenAttribute)
        }
        return nil
    }

    /// Identifier of the focused element or of its nearest ancestor that has one.
    func focusedIdentifier() -> String? {
        var current = element(app, kAXFocusedUIElementAttribute)
        for _ in 0..<64 {
            guard let focused = current else { break }
            if let found = identifier(focused), !found.isEmpty { return found }
            current = element(focused, kAXParentAttribute)
        }
        return nil
    }

    func identifier(_ element: AXUIElement) -> String? {
        attribute(element, kAXIdentifierAttribute) as? String
    }

    func value(_ element: AXUIElement) -> String? {
        let value = attribute(element, kAXValueAttribute)
        if let string = value as? String { return string }
        return (value as? NSNumber)?.stringValue
    }

    func isEnabled(_ element: AXUIElement) -> Bool? {
        attribute(element, kAXEnabledAttribute) as? Bool
    }

    func rowCount(_ table: AXUIElement) -> Int? {
        (attribute(table, kAXRowsAttribute) as? [AXUIElement])?.count
    }

    /// Text of the first text cell in the first selected row of a table or outline.
    func selectedName(_ table: AXUIElement) -> String? {
        guard let row = elements(table, kAXSelectedRowsAttribute).first else { return nil }
        return firstText(in: row)
    }

    /// The row of a table or outline whose title, or else first text, is `title`.
    func row(titled title: String, in table: AXUIElement) -> AXUIElement? {
        (attribute(table, kAXRowsAttribute) as? [AXUIElement])?.first {
            attribute($0, kAXTitleAttribute) as? String == title || firstText(in: $0) == title
        }
    }

    /// Selects a row as a click would; rows have no press action.
    func select(_ row: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success
    }

    /// True if the element is marked hidden or takes no room.
    func isHidden(_ element: AXUIElement) -> Bool {
        if attribute(element, kAXHiddenAttribute) as? Bool == true { return true }
        guard let value = attribute(element, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID()
        else { return false }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) && size.width < 1
    }

    func press(_ element: AXUIElement) -> Bool {
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        // A press that opens a menu does not return until the menu closes, and times out.
        return result == .success || result == .cannotComplete
    }

    private func firstText(in element: AXUIElement) -> String? {
        let role = attribute(element, kAXRoleAttribute) as? String
        if role == kAXStaticTextRole || role == kAXTextFieldRole { return value(element) }
        return elements(element, kAXChildrenAttribute).lazy.compactMap { firstText(in: $0) }.first
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func elements(_ parent: AXUIElement, _ name: String) -> [AXUIElement] {
        attribute(parent, name) as? [AXUIElement] ?? []
    }
}
