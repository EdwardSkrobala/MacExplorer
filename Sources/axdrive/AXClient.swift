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
        rows(table).first {
            attribute($0, kAXTitleAttribute) as? String == title || firstText(in: $0) == title
        }
    }

    /// Each row's title, or else its first text.
    func rowNames(_ table: AXUIElement) -> [String] {
        rows(table).map {
            if let title = attribute($0, kAXTitleAttribute) as? String, !title.isEmpty { return title }
            return firstText(in: $0) ?? ""
        }
    }

    /// The first text of the topmost row in view.
    func topRowName(_ table: AXUIElement) -> String? {
        elements(table, kAXVisibleRowsAttribute).first.flatMap(firstText)
    }

    private func rows(_ table: AXUIElement) -> [AXUIElement] {
        elements(table, kAXRowsAttribute)
    }

    func title(_ element: AXUIElement) -> String? {
        attribute(element, kAXTitleAttribute) as? String
    }

    /// True if the element or anything in it has this help text (a tool tip).
    func hasHelp(_ help: String, _ element: AXUIElement) -> Bool {
        attribute(element, kAXHelpAttribute) as? String == help
            || elements(element, kAXChildrenAttribute).contains { hasHelp(help, $0) }
    }

    /// The column header buttons of a table. A hidden column's has no width.
    func headers(_ table: AXUIElement) -> [AXUIElement] {
        guard let header = element(table, kAXHeaderAttribute) else { return [] }
        return elements(header, kAXChildrenAttribute).filter { (frame($0)?.width ?? 0) >= 1 && title($0) != nil }
    }

    /// In screen coordinates, from the top left.
    func frame(_ element: AXUIElement) -> CGRect? {
        var frame = CGRect.zero
        guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
              AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
        else { return nil }
        return frame
    }

    var windowFrame: CGRect? { elements(app, kAXWindowsAttribute).first.flatMap(frame) }

    /// Where to aim at a row: just inside its first text, where the name is.
    func rowPoint(_ row: AXUIElement) -> CGPoint? {
        guard let frame = firstTextElement(in: row).flatMap(frame) ?? frame(row) else { return nil }
        return CGPoint(x: frame.minX + min(12, frame.width / 2), y: frame.midY)
    }

    /// A menu item of an open context menu, or of anything but the menu bar.
    func menuItem(titled title: String) -> AXUIElement? {
        outsideMenuBar(role: kAXMenuItemRole) { self.title($0) == title }
    }

    /// The frame of the app's main window, and of the text in it that reads `text`.
    func mainWindow() -> CGRect? {
        element(app, kAXMainWindowAttribute).flatMap(frame)
    }

    func frameInMainWindow(ofText text: String) -> CGRect? {
        var queue = element(app, kAXMainWindowAttribute).map { [$0] } ?? []
        var next = 0
        while next < queue.count, next < 20_000 {
            let found = queue[next]
            next += 1
            if value(found) == text { return frame(found) }
            queue += elements(found, kAXChildrenAttribute)
        }
        return nil
    }

    /// The item of an open context menu at `path`, submenus included, open or not.
    func contextMenuItem(_ path: [String]) -> AXUIElement? {
        guard let first = path.first, var current = menuItem(titled: first) else { return nil }
        for title in path.dropFirst() {
            let menus = elements(current, kAXChildrenAttribute)
            let items = menus.flatMap { elements($0, kAXChildrenAttribute) }
            guard let next = items.first(where: { self.title($0) == title }) else { return nil }
            current = next
        }
        return current
    }

    /// The item of the menu bar at `path`, found and pressed without opening the menus.
    func menuBarItem(_ path: [String]) -> AXUIElement? {
        var current = element(app, kAXMenuBarAttribute)
        for title in path {
            // An item holds its submenu in an AXMenu, which has no title of its own.
            let items = current.map { elements($0, kAXChildrenAttribute) } ?? []
            let below = items.flatMap {
                attribute($0, kAXRoleAttribute) as? String == kAXMenuRole ? elements($0, kAXChildrenAttribute) : [$0]
            }
            current = below.first { self.title($0) == title }
        }
        return current
    }

    var hasOpenMenu: Bool { outsideMenuBar(role: kAXMenuRole) { _ in true } != nil }

    private func outsideMenuBar(role wanted: String, where matches: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue = elements(app, kAXChildrenAttribute)
        var next = 0
        while next < queue.count, next < 20_000 {
            let element = queue[next]
            next += 1
            let role = attribute(element, kAXRoleAttribute) as? String
            if role == kAXMenuBarRole { continue }
            if role == wanted, matches(element) { return element }
            queue += elements(element, kAXChildrenAttribute)
        }
        return nil
    }

    /// The process whose element is on top at `point`.
    static func owner(at point: CGPoint) -> pid_t? {
        var found: AXUIElement?
        var pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found
        ) == .success, let found, AXUIElementGetPid(found, &pid) == .success else { return nil }
        return pid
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
        firstTextElement(in: element).flatMap(value)
    }

    private func firstTextElement(in element: AXUIElement) -> AXUIElement? {
        let role = attribute(element, kAXRoleAttribute) as? String
        if role == kAXStaticTextRole || role == kAXTextFieldRole { return element }
        return elements(element, kAXChildrenAttribute).lazy.compactMap { firstTextElement(in: $0) }.first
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
