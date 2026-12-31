import AppKit
import ExplorerCore

extension TabColor {
    var nsColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        }
    }

    var name: String { String(describing: self).capitalized }
}

struct TabStripItem: Equatable {
    var id: UUID
    var title: String
    var isPinned: Bool
    var color: TabColor?
    var isSelected: Bool
}

/// The tabs, right of the traffic lights: pinned ones first as icons, then the others.
final class TabStripView: NSVisualEffectView {
    var onSelect: (UUID) -> Void = { _ in }
    var onClose: (UUID) -> Void = { _ in }
    var onNew: () -> Void = {}
    /// The drag of a tab has ended at this point of the screen.
    var onDragEnded: (_ id: UUID, _ screenPoint: NSPoint) -> Void = { _, _ in }
    var makeMenu: (UUID) -> NSMenu? = { _ in nil }

    private static let leading: CGFloat = 80
    private static let pinnedWidth: CGFloat = 36
    private static let maximumWidth: CGFloat = 200
    private static let newWidth: CGFloat = 28
    /// Narrower, and the close button would take the middle of the tab.
    private static let minimumWidth: CGFloat = 60
    /// Kept empty at the right, as the window is dragged by the empty part of the strip.
    private static let dragGap: CGFloat = 60

    private var items: [TabStripItem] = []
    private var tabs: [TabView] = []
    private let newButton = NSButton()
    /// The leftmost tab shown, when they do not all fit.
    private var first = 0

    init() {
        super.init(frame: .zero)
        material = .titlebar
        blendingMode = .withinWindow
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("tabStrip")
        newButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Tab")
        newButton.isBordered = false
        newButton.refusesFirstResponder = true
        newButton.target = self
        newButton.action = #selector(newTab)
        newButton.setAccessibilityIdentifier("newTab")
        addSubview(newButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func newTab() { onNew() }

    // Left to itself the window server drags the window from anywhere in the title bar, tabs
    // included; so the window is not movable, and only the empty part of the strip asks for it.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.performZoom(nil)
        } else {
            window?.performDrag(with: event)
        }
    }

    func show(_ items: [TabStripItem]) {
        guard items != self.items else { return }
        // Views are kept by tab, so that one being pressed stays.
        let old = Dictionary(uniqueKeysWithValues: tabs.map { ($0.item.id, $0) })
        self.items = items
        tabs = items.enumerated().map { index, item in
            let tab = old[item.id] ?? TabView(item: item, strip: self)
            tab.item = item
            tab.setAccessibilityIdentifier("tab\(index)")
            tab.closeButton.setAccessibilityIdentifier("tabClose\(index)")
            if tab.superview == nil { addSubview(tab) }
            return tab
        }
        for tab in old.values where !tabs.contains(tab) { tab.removeFromSuperview() }
        setAccessibilityChildren(tabs + [newButton])
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let pinned = items.count { $0.isPinned }
        let others = items.count - pinned
        let available = max(0, bounds.width - Self.leading - Self.newWidth - 8 - Self.dragGap)
        let room = available - CGFloat(pinned) * Self.pinnedWidth
        let width = others > 0
            ? max(Self.minimumWidth, min(Self.maximumWidth, room / CGFloat(others))) : 0
        let widths = items.map { $0.isPinned ? Self.pinnedWidth : width }
        // Those that do not fit are hidden; the selected one never is.
        func span(_ from: Int, _ to: Int) -> CGFloat { widths[from..<to].reduce(0, +) }
        let selected = items.firstIndex { $0.isSelected } ?? 0
        first = max(0, min(first, selected))
        while first < selected, span(first, selected + 1) > available { first += 1 }
        while first > 0, span(first - 1, items.count) <= available { first -= 1 }
        var x = Self.leading - span(0, first)
        var end = Self.leading
        for (index, tab) in tabs.enumerated() {
            let w = widths[index]
            tab.isHidden = index < first || x + w > Self.leading + available + 0.5
            if !tab.isDragged { tab.frame = NSRect(x: x, y: (bounds.height - 28) / 2, width: w - 2, height: 28) }
            x += w
            if !tab.isHidden { end = x }
        }
        newButton.frame = NSRect(x: end + 4, y: (bounds.height - 22) / 2, width: 22, height: 22)
    }

    /// Where a tab dropped at this point of the strip goes.
    func index(atScreen point: NSPoint, excluding id: UUID) -> Int {
        guard let window else { return items.count }
        let x = convert(window.convertPoint(fromScreen: point), from: nil).x
        return tabs.filter { $0.item.id != id && $0.restingMidX < x - 2 }.count
    }

    func contains(screenPoint point: NSPoint) -> Bool {
        guard let window else { return false }
        return bounds.contains(convert(window.convertPoint(fromScreen: point), from: nil))
    }
}

/// One tab: colour stripe, icon, title and close button.
private final class TabView: NSView {
    var item: TabStripItem { didSet { apply() } }
    private unowned let strip: TabStripView
    private let icon = NSImageView(image: NSWorkspace.shared.icon(for: .folder))
    private let label = NSTextField(labelWithString: "")
    let closeButton = NSButton()
    private(set) var isDragged = false
    private var press: (point: NSPoint, originX: CGFloat)?

    var restingMidX: CGFloat { frame.midX }

    init(item: TabStripItem, strip: TabStripView) {
        self.item = item
        self.strip = strip
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityElement(false)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")
        closeButton.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        closeButton.isBordered = false
        closeButton.refusesFirstResponder = true
        closeButton.target = self
        closeButton.action = #selector(close)
        [icon, label, closeButton].forEach(addSubview)
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func apply() {
        label.stringValue = item.title
        label.isHidden = item.isPinned
        closeButton.isHidden = item.isPinned
        toolTip = item.title
        setAccessibilityLabel(item.title)
        let state = [
            item.title, item.isSelected ? "selected" : nil, item.isPinned ? "pinned" : nil,
            item.color.map { "colour \($0.name)" },
        ]
        setAccessibilityValue(state.compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: item.isPinned ? (bounds.width - 16) / 2 : 8, y: 6, width: 16, height: 16)
        label.frame = NSRect(x: 30, y: 6, width: max(0, bounds.width - 52), height: 16)
        closeButton.frame = NSRect(x: bounds.width - 22, y: 6, width: 16, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        if item.isSelected {
            NSColor.controlBackgroundColor.setFill()
            shape.fill()
        }
        if let color = item.color {
            shape.addClip()
            color.nsColor.setFill()
            NSRect(x: 0, y: bounds.height - 3, width: bounds.width, height: 3).fill()
        }
    }

    // The strip is in the title bar, where a drag would otherwise move the window.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === closeButton ? hit : self
    }

    override func accessibilityPerformPress() -> Bool {
        strip.onSelect(item.id)
        return true
    }

    @objc private func close() { strip.onClose(item.id) }

    override func menu(for event: NSEvent) -> NSMenu? { strip.makeMenu(item.id) }

    override func mouseDown(with event: NSEvent) {
        press = (event.locationInWindow, frame.minX)
        strip.onSelect(item.id)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press else { return }
        let dx = event.locationInWindow.x - press.point.x
        if !isDragged, hypot(dx, event.locationInWindow.y - press.point.y) < 6 { return }
        isDragged = true
        setFrameOrigin(NSPoint(x: press.originX + dx, y: frame.minY))
    }

    override func mouseUp(with event: NSEvent) {
        press = nil
        guard isDragged, let window else { return }
        isDragged = false
        strip.needsLayout = true
        strip.onDragEnded(item.id, window.convertPoint(toScreen: event.locationInWindow))
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, !item.isPinned { strip.onClose(item.id) }
    }
}
