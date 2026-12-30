import AppKit
import ExplorerCore

/// The window shell: tab strip, nav row and content, top to bottom.
final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    private let tabStrip = TabStripView()
    private let content = NSBox()
    /// Stands in for the address bar: the current path as plain text.
    private let addressBar = NSTextField(labelWithString: "")
    private let navBar: NavBarView
    private let dispatcher = CommandDispatcher(bindings: .defaults)
    private var keyMonitor: Any?
    private let state: BrowserState
    private let fileTable: FileTableViewController
    private var isShowingAlert = false

    init(start: URL, persists: Bool) {
        state = BrowserState(start: start, persists: persists)
        fileTable = FileTableViewController(state: state)
        navBar = NavBarView(addressBar: addressBar)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 640, height: 400)
        super.init(window: window)
        shouldCascadeWindows = false
        window.delegate = self

        layoutViews(in: window)
        showLocation()
        state.onChange = { [weak self] in
            self?.showLocation()
            self?.fileTable.update()
        }
        state.onBrokenLink = { [weak self] in self?.showBrokenLinkAlert() }
        setUpCommands()
        state.reload()
        loadRootName()
    }

    /// The startup volume's name is read from disk, so it arrives after the window does.
    private func loadRootName() {
        Task {
            guard let name = await Self.startupVolumeName() else { return }
            navBar.rootName = name
            showLocation()
        }
    }

    @concurrent private static func startupVolumeName() async -> String? {
        PathParser.segments(for: URL(filePath: "/", directoryHint: .isDirectory)).first?.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setUpCommands() {
        navBar.onBack = { [weak self] in self?.state.goBack() }
        navBar.onForward = { [weak self] in self?.state.goForward() }
        navBar.onUp = { [weak self] in self?.state.goUp() }
        navBar.onSelectRecent = { [weak self] in self?.state.navigate(to: $0) }

        // `editAddress` has no handler until there is an address field to edit.
        dispatcher.handlers = [
            .goBack: { [weak self] in self?.state.goBack() },
            .goForward: { [weak self] in self?.state.goForward() },
            .goUp: { [weak self] in self?.state.goUp() },
            .openSelection: { [weak self] in self?.fileTable.openSelection() },
            .refresh: { [weak self] in self?.state.reload() },
        ]
        dispatcher.isAvailable = { [weak self] command in
            command != .openSelection || self?.fileTable.isFocused == true
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Not ours if it goes to another window, or to a sheet on this one.
            guard let self, let window, event.window === window else { return event }
            let isTextInput = window.firstResponder is NSText
            return dispatcher.handle(event, firstResponderIsTextInput: isTextInput) ? nil : event
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// One alert, however many broken links were opened at once.
    private func showBrokenLinkAlert() {
        guard !isShowingAlert, let window else { return }
        isShowingAlert = true
        let alert = NSAlert()
        alert.messageText = "The item can't be opened because the original can't be found."
        alert.beginSheetModal(for: window) { [weak self] _ in self?.isShowingAlert = false }
    }

    private func showLocation() {
        let folder = state.history.current
        // Display names need a metadata fetch, which the main thread must not do.
        let title = folder.folderTitle(rootName: navBar.rootName)
        window?.title = title
        tabStrip.title = title
        addressBar.stringValue = folder.standardizedFileURL.path
        navBar.update(state.history)
    }

    private func layoutViews(in window: NSWindow) {
        guard let root = window.contentView else { return }
        content.boxType = .custom
        content.titlePosition = .noTitle
        content.borderWidth = 0
        content.contentViewMargins = .zero
        content.fillColor = .controlBackgroundColor
        content.setAccessibilityElement(true)
        content.setAccessibilityRole(.group)
        content.setAccessibilityIdentifier("content")

        for view in [tabStrip, navBar, content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
        }
        // Finder's hairline under the toolbar; the two backgrounds alone are nearly identical in dark mode.
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(separator)

        content.contentView = fileTable.view

        addressBar.lineBreakMode = .byTruncatingHead
        addressBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addressBar.setAccessibilityIdentifier("addressBar")

        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: navBar.bottomAnchor),
            tabStrip.topAnchor.constraint(equalTo: root.topAnchor),
            tabStrip.heightAnchor.constraint(equalToConstant: 36),
            navBar.topAnchor.constraint(equalTo: tabStrip.bottomAnchor),
            navBar.heightAnchor.constraint(equalToConstant: 40),
            content.topAnchor.constraint(equalTo: navBar.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
    }
}
