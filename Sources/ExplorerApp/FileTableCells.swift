import AppKit
import ExplorerCore

/// A single line of text, vertically centred.
class TextCellView: NSTableCellView {
    fileprivate let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier, leading: CGFloat = 2) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// 16 pt icon and name.
final class NameCellView: TextCellView {
    private let icon = NSImageView()
    private var path = ""

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(identifier: identifier, leading: 24)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        imageView = icon
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(_ item: FileItem, icons: IconCache) {
        label.stringValue = item.name
        let path = item.url.path(percentEncoded: false)
        self.path = path
        if let cached = icons.cachedIcon(for: path) {
            icon.image = cached
            return
        }
        icon.image = item.isDirectory ? icons.folderPlaceholder : icons.filePlaceholder
        Task {
            let loaded = await icons.icon(for: path)
            // The cell may show another row by now.
            if self.path == path { icon.image = loaded }
        }
    }
}
