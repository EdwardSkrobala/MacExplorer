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
    private let cup = NavBarView.button("cup.and.saucer", label: "Keep awake", identifier: "keepAwake")
    private let cupOptions = NavBarView.button(
        "chevron.down", label: "Keep awake options", identifier: "keepAwakeOptions"
    )
    private let searchField = NSSearchField()
    private var keepAwake: KeepAwake?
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

        for (button, action) in [(cup, #selector(toggleKeepAwake)), (cupOptions, #selector(showKeepAwakeOptions))] {
            button.target = self
            button.action = action
        }
        let menu = NSMenu()
        menu.delegate = self
        cup.menu = menu

        let buttons = NSStackView(views: [sidebarToggle, back, forward, up, recent])
        buttons.spacing = 4
        let awake = NSStackView(views: [cup, cupOptions])
        awake.spacing = 0
        for view in [buttons, addressBar, awake, searchField] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            addressBar.leadingAnchor.constraint(equalTo: buttons.trailingAnchor, constant: 12),
            addressBar.trailingAnchor.constraint(equalTo: awake.leadingAnchor, constant: -12),
            awake.trailingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: -8),
            cupOptions.widthAnchor.constraint(equalToConstant: 16),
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

    /// The cup is filled while it is on.
    func update(_ keepAwake: KeepAwake) {
        self.keepAwake = keepAwake
        let symbol = keepAwake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Keep awake")
        cup.image = image?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) ?? image
        cup.contentTintColor = keepAwake.isOn ? .controlAccentColor : nil
        cup.setAccessibilityValue(keepAwake.isOn ? "On" : "Off")
    }

    private static let keepAwakeTitles: [(KeepAwakeMode, String)] = [
        (.indefinitely, "Indefinitely"), (.quarterHour, "15 min"), (.oneHour, "1 h"), (.twoHours, "2 h"),
        (.fourHours, "4 h"), (.untilOperationsFinish, "Until file operations finish"),
    ]

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        guard let keepAwake else { return }
        for (mode, title) in Self.keepAwakeTitles {
            let item = menu.addItem(withTitle: title, action: #selector(selectKeepAwake), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            item.state = keepAwake.mode == mode ? .on : .off
            // With nothing running there is nothing to wait for.
            item.isEnabled = mode != .untilOperationsFinish || keepAwake.operationsRunning
        }
        menu.addItem(.separator())
        let display = menu.addItem(withTitle: "Keep display on", action: #selector(toggleDisplay), keyEquivalent: "")
        display.target = self
        display.state = keepAwake.keepsDisplayOn ? .on : .off
    }

    @objc private func toggleKeepAwake() { keepAwake?.toggle() }
    @objc private func toggleDisplay() { keepAwake?.keepsDisplayOn.toggle() }

    @objc private func selectKeepAwake(_ item: NSMenuItem) {
        if let mode = item.representedObject as? KeepAwakeMode { keepAwake?.start(mode) }
    }

    @objc private func showKeepAwakeOptions() {
        let menu = NSMenu()
        fill(menu)
        let below = cupOptions.isFlipped ? cupOptions.bounds.maxY + 4 : -4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: cupOptions)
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
        if identifier != "keepAwakeOptions" {
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        }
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

extension NavBarView: NSMenuDelegate {
    /// The cup's right-click menu, as things are now.
    func menuNeedsUpdate(_ menu: NSMenu) {
        fill(menu)
    }
}
