import ApplicationServices

/// Reads and presses the accessibility elements of one running app.
struct AXClient {
    let app: AXUIElement

    init(pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
    }

    var hasWindow: Bool { !elements(app, kAXWindowsAttribute).isEmpty }

    func activate() {
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    /// Breadth first, windows before the menu bar, so shallow controls are found before table cells.
    func find(_ identifier: String) -> AXUIElement? {
        var queue = elements(app, kAXWindowsAttribute) + elements(app, kAXChildrenAttribute)
        var next = 0
        while next < queue.count, next < 20_000 {
            let element = queue[next]
            next += 1
            if self.identifier(element) == identifier { return element }
            queue += elements(element, kAXChildrenAttribute)
        }
        return nil
    }

    func focusedIdentifier() -> String? {
        element(app, kAXFocusedUIElementAttribute).flatMap(identifier)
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

    func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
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
