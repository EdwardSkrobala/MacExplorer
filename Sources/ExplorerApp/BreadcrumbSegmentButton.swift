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
