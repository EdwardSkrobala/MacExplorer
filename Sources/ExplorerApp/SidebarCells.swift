import AppKit
import ExplorerCore

/// A section header.
final class SidebarHeaderView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebarHeader")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// Symbol, name and, on a volume that can be ejected, the eject button.
final class SidebarItemView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebarItem")

    var onEject: (() -> Void)?
    private let eject = NSButton()
    private var ejectWidth: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier

        let icon = NSImageView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView = icon
        textField = label

        eject.image = NSImage(systemSymbolName: "eject.fill", accessibilityDescription: "Eject")
        eject.isBordered = false
        eject.contentTintColor = .secondaryLabelColor
        eject.target = self
        eject.action = #selector(ejectClicked)

        for view in [icon, label, eject] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        let ejectWidth = eject.widthAnchor.constraint(equalToConstant: 0)
        self.ejectWidth = ejectWidth
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.widthAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: eject.leadingAnchor, constant: -4),
            eject.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            ejectWidth,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(_ item: SidebarItem) {
        textField?.stringValue = item.title
        imageView?.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        let canEject = item.kind == .volume(ejectable: true)
        let alpha: CGFloat = item.isAvailable ? 1 : 0.4
        imageView?.alphaValue = alpha
        textField?.alphaValue = alpha
        toolTip = item.isAvailable ? nil : "Not available"
        textField?.setAccessibilityHelp(toolTip)
        eject.isHidden = !canEject
        ejectWidth?.constant = canEject ? 16 : 0
        eject.toolTip = "Eject \(item.title)"
        eject.setAccessibilityIdentifier("eject-\(item.title)")
        eject.setAccessibilityLabel("Eject \(item.title)")
    }

    @objc private func ejectClicked() { onEject?() }
}
