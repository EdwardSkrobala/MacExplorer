import AppKit
import ExplorerCore

/// A single line of text, vertically centred. Laid out by frames: Auto Layout in every cell
/// costs too much of the time to first paint.
class TextCellView: NSTableCellView {
    private static let labelHeight = NSTextField(labelWithString: "Ag").fittingSize.height

    fileprivate let label = NSTextField(labelWithString: "")
    private let leading: CGFloat
    private let colour: NSColor
    private let dimmedColour: NSColor
    /// True for a hidden item.
    fileprivate var isDimmed = false {
        didSet { applyColour() }
    }

    init(
        identifier: NSUserInterfaceItemIdentifier, leading: CGFloat = 2,
        colour: NSColor = .secondaryLabelColor, dimmedColour: NSColor = .tertiaryLabelColor
    ) {
        self.leading = leading
        self.colour = colour
        self.dimmedColour = dimmedColour
        super.init(frame: .zero)
        self.identifier = identifier
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        textField = label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// A column beside the name.
    func configure(_ text: String, dimmed: Bool) {
        label.stringValue = text
        isDimmed = dimmed
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColour() }
    }

    /// Hidden items are a shade fainter, as in Finder, except on the highlight of a selected row.
    private func applyColour() {
        label.textColor = isDimmed && backgroundStyle != .emphasized ? dimmedColour : colour
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        // The text itself goes where asked; a label's frame is a little wider than that.
        let text = centred(x: leading, width: bounds.width - leading - 2, height: Self.labelHeight)
        label.frame = label.frame(forAlignmentRect: text)
    }

    fileprivate func centred(x: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
        NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: max(0, width), height: height)
    }
}

/// A check box of the selection.
final class CheckCellView: NSTableCellView {
    let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    var onClick: ((NSButton) -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        box.target = self
        box.action = #selector(clicked)
        box.controlSize = .small
        addSubview(box)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        box.frame = NSRect(x: 2, y: ((bounds.height - 16) / 2).rounded(), width: 16, height: 16)
    }

    @objc private func clicked() { onClick?(box) }
}

/// The colours of an item's tags, overlapping as in Finder.
private final class TagDotsView: NSView {
    static let size = 9.0, step = 6.0
    var colours: [TagColor] = [] {
        didSet { needsDisplay = true }
    }
    var width: Double { colours.isEmpty ? 0 : Self.size + Double(colours.count - 1) * Self.step }

    override func draw(_ dirtyRect: NSRect) {
        for (index, colour) in colours.enumerated() {
            let dot = NSBezierPath(ovalIn: NSRect(
                x: Double(index) * Self.step, y: 0, width: Self.size, height: Self.size
            ).insetBy(dx: 0.5, dy: 0.5))
            if colour == .none {
                NSColor.secondaryLabelColor.setStroke()
                dot.stroke()
            } else {
                colour.nsColor.setFill()
                dot.fill()
            }
        }
    }
}

extension TagColor {
    var nsColor: NSColor {
        switch self {
        case .none: .clear
        case .gray: .systemGray
        case .green: .systemGreen
        case .purple: .systemPurple
        case .blue: .systemBlue
        case .yellow: .systemYellow
        case .red: .systemRed
        case .orange: .systemOrange
        }
    }
}

private extension ProjectBadge {
    var symbol: String {
        switch self {
        case .git: "arrow.triangle.branch"
        case .terraform: "square.stack.3d.up.fill"
        case .docker: "shippingbox.fill"
        case .node: "hexagon.fill"
        case .swift: "s.circle.fill"
        case .rust: "gearshape.fill"
        case .go: "g.circle.fill"
        case .python: "p.circle.fill"
        case .java: "j.circle.fill"
        case .ruby: "diamond.fill"
        case .xcode: "hammer.fill"
        }
    }
}

/// 16 pt icon and name.
final class NameCellView: TextCellView {
    private let icon = NSImageView()
    private var iconKey: IconCache.Key?
    private let dots = TagDotsView()
    /// Made for the first badge: most rows have none.
    private var badge: NSImageView?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(identifier: identifier, leading: 24, colour: .labelColor, dimmedColour: .secondaryLabelColor)
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        imageView = icon
        addSubview(dots)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        icon.frame = centred(x: 2, width: 16, height: 16)
        badge?.frame = NSRect(x: 10, y: icon.frame.minY - 2, width: 10, height: 10)
        guard !dots.colours.isEmpty else { return }
        // After the name, which is cut short to leave them room.
        let room = bounds.width - 24 - 2 - dots.width - 4
        // With the margins a label draws its text inside.
        let text = min(label.intrinsicContentSize.width.rounded(.up) + 4, max(0, room))
        label.frame.size.width = text
        dots.frame = centred(x: label.frame.minX + text + 4, width: dots.width, height: TagDotsView.size)
    }

    func configure(_ item: FileItem, icons: IconCache, isCut: Bool = false, badge: ProjectBadge? = nil) {
        label.stringValue = item.name
        isDimmed = item.isHidden || isCut
        icon.alphaValue = item.isHidden || isCut ? 0.5 : 1
        let tags = item.tags.isEmpty ? nil : "Tags: \(item.tagText)"
        let help = [isCut ? "Cut" : nil, tags].compactMap { $0 }.joined(separator: ", ")
        label.setAccessibilityHelp(help.isEmpty ? nil : help)
        dots.colours = item.tags.prefix(3).map(\.color)
        show(badge)
        resizeSubviews(withOldSize: bounds.size)
        let key = IconCache.Key(item)
        iconKey = key
        if let cached = icons.cachedIcon(for: key) {
            icon.image = cached
            return
        }
        icon.image = item.isDirectory ? icons.folderPlaceholder : icons.filePlaceholder
        Task {
            let loaded = await icons.icon(for: key)
            // The cell may show another row by now.
            if iconKey == key { icon.image = loaded }
        }
    }

    private func show(_ project: ProjectBadge?) {
        guard let project else {
            badge?.isHidden = true
            return
        }
        let view = badge ?? NSImageView()
        if badge == nil {
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.white.cgColor
            view.layer?.cornerRadius = 5
            view.imageScaling = .scaleProportionallyDown
            addSubview(view)
            badge = view
        }
        view.isHidden = false
        view.image = NSImage(systemSymbolName: project.symbol, accessibilityDescription: project.kindText)?
            .withSymbolConfiguration(
                // Coloured, not tinted: a selected row would turn a template white, like the disc.
                NSImage.SymbolConfiguration(pointSize: 7, weight: .bold)
                    .applying(.init(paletteColors: [.black]))
            )
    }
}
