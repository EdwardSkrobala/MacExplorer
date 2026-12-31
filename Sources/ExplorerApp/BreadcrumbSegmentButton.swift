import AppKit

/// A borderless button of the breadcrumb bar, highlighted under the pointer.
final class BreadcrumbSegmentButton: NSButton {
    private var isHovered = false {
        didSet { needsDisplay = true }
    }

    init(title: String, identifier: String) {
        super.init(frame: .zero)
        self.title = title
        font = .systemFont(ofSize: NSFont.systemFontSize)
        cell?.lineBreakMode = .byTruncatingMiddle
        contentTintColor = .labelColor
        setUp(identifier: identifier)
    }

    init(symbol: String, label: String, identifier: String) {
        super.init(frame: .zero)
        title = ""
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        imagePosition = .imageOnly
        contentTintColor = .secondaryLabelColor
        toolTip = label
        setAccessibilityLabel(label)
        setUp(identifier: identifier)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Dropping files

    /// What a drag over the button would do; set for the buttons that take drops.
    var dragOver: ((any NSDraggingInfo) -> NSDragOperation)?
    var dragLeft: (() -> Void)?
    var dropped: ((any NSDraggingInfo) -> Bool)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = dragOver?(sender) ?? []
        isHovered = !operation.isEmpty
        return operation
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        isHovered = false
        dragLeft?()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) { draggingExited(sender) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropped?(sender) ?? false
    }

    private func setUp(identifier: String) {
        isBordered = false
        setAccessibilityIdentifier(identifier)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override var isHidden: Bool {
        didSet { if isHidden { isHovered = false } }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        super.draw(dirtyRect)
    }
}
