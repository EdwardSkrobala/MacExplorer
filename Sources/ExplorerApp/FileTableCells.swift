import AppKit
import ExplorerCore

/// A single line of text, vertically centred. Laid out by frames: Auto Layout in every cell
/// costs too much of the time to first paint.
class TextCellView: NSTableCellView {
    private static let labelHeight = NSTextField(labelWithString: "Ag").fittingSize.height

    fileprivate let label = NSTextField(labelWithString: "")
    private let leading: CGFloat

    init(identifier: NSUserInterfaceItemIdentifier, leading: CGFloat = 2) {
        self.leading = leading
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

    /// A column beside the name. Hidden items are a shade fainter, as in Finder; both colours
    /// are semantic, so a selected row still reads.
    func configure(_ text: String, dimmed: Bool) {
        label.stringValue = text
        label.textColor = dimmed ? .tertiaryLabelColor : .secondaryLabelColor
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

/// 16 pt icon and name.
final class NameCellView: TextCellView {
    private let icon = NSImageView()
    private var iconKey: IconCache.Key?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(identifier: identifier, leading: 24)
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        imageView = icon
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        icon.frame = centred(x: 2, width: 16, height: 16)
    }

    func configure(_ item: FileItem, icons: IconCache) {
        label.stringValue = item.name
        label.textColor = item.isHidden ? .secondaryLabelColor : .labelColor
        icon.alphaValue = item.isHidden ? 0.5 : 1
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
}
