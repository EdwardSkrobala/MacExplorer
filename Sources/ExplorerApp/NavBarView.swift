import AppKit
import ExplorerCore

extension URL {
    /// A folder's short name, without reading the disk; "/" goes by the startup volume's name.
    func folderTitle(rootName: String) -> String {
        path == "/" ? rootName : lastPathComponent.replacingOccurrences(of: ":", with: "/")
    }
}

/// The nav row: Back, Forward, Up and Recent, then the address bar and the search field.
final class NavBarView: NSVisualEffectView {
    var onToggleSidebar: (() -> Void)?
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    var onUp: (() -> Void)?
    var onSelectRecent: ((URL) -> Void)?

    private let sidebarToggle = NavBarView.button("sidebar.left", label: "Sidebar", identifier: "sidebarToggle")
    private let back = NavBarView.button("chevron.left", label: "Back", identifier: "navBack")
    private let forward = NavBarView.button("chevron.right", label: "Forward", identifier: "navForward")
    private let up = NavBarView.button("arrow.up", label: "Up", identifier: "navUp")
    private let recent = NavBarView.button("chevron.down", label: "Recent folders", identifier: "navRecent")
    private let searchField = NSSearchField()
    private var history: NavigationHistory?
    /// What the root folder is called in the Recent menu.
    var rootName = "/"

    init(addressBar: NSView) {
        super.init(frame: .zero)
        material = .headerView
        blendingMode = .withinWindow
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("navRow")

        for (button, action) in [
            (sidebarToggle, #selector(toggleSidebar)), (back, #selector(goBack)), (forward, #selector(goForward)),
            (up, #selector(goUp)), (recent, #selector(showRecent)),
        ] {
            button.target = self
            button.action = action
        }

        // Disabled until search exists.
        searchField.isEnabled = false
        searchField.placeholderString = "Search"
        searchField.setAccessibilityIdentifier("searchField")

        let buttons = NSStackView(views: [sidebarToggle, back, forward, up, recent])
        buttons.spacing = 4
        for view in [buttons, addressBar, searchField] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            addressBar.leadingAnchor.constraint(equalTo: buttons.trailingAnchor, constant: 12),
            addressBar.trailingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: -12),
            addressBar.heightAnchor.constraint(equalToConstant: 28),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            searchField.widthAnchor.constraint(equalToConstant: 220),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(_ history: NavigationHistory) {
        self.history = history
        back.isEnabled = history.canGoBack
        forward.isEnabled = history.canGoForward
        up.isEnabled = history.canGoUp
    }

    private static func button(_ symbol: String, label: String, identifier: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        let button = NSButton(
            image: image.withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) ?? image,
            target: nil,
            action: nil
        )
        button.isBordered = false
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.setAccessibilityIdentifier(identifier)
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }

    @objc private func toggleSidebar() { onToggleSidebar?() }
    @objc private func goBack() { onBack?() }
    @objc private func goForward() { onForward?() }
    @objc private func goUp() { onUp?() }

    @objc private func showRecent() {
        guard let history else { return }
        // A generic icon: the folder's own would have to be read from disk.
        let icon = NSWorkspace.shared.icon(for: .folder)
        icon.size = NSSize(width: 16, height: 16)
        let menu = NSMenu()
        for url in history.recent {
            let name = url.folderTitle(rootName: rootName)
            let item = NSMenuItem(title: name, action: #selector(selectRecent), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.image = icon
            item.state = url == history.current ? .on : .off
            menu.addItem(item)
        }
        let below = recent.isFlipped ? recent.bounds.maxY + 4 : -4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: recent)
    }

    @objc private func selectRecent(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { onSelectRecent?(url) }
    }
}
