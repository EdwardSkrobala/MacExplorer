import AppKit
import ExplorerCore

/// The window shell: tab strip, nav row, content (sidebar beside file table) and status bar,
/// top to bottom.
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private let tabStrip = TabStripView()
    private let content = NSBox()
    private let addressBar = AddressBarView()
    private let navBar: NavBarView
    private let dispatcher = CommandDispatcher(bindings: .defaults)
    private var keyMonitor: Any?
    private let state: BrowserState
    private let fileTable: FileTableViewController
    private let sidebar: SidebarViewController
    private let split: SidebarSplit
    private let statusBar = StatusBarView()
    private let sizer = SelectionSizer()
    private let volumes = VolumeMonitor()
    private var isShowingAlert = false
    /// Nil if where we are is neither restored nor saved.
    private let saver: WindowStateSaver?
    /// The bookmark of the folder at `path`, made off the main thread as soon as we are there.
    private var bookmark: (path: String, data: Data?)?

    /// Starts in `open`, or else where the last run left off, or else at home.
    init(open: URL?, persists: Bool, saver: WindowStateSaver? = nil) {
        self.saver = saver
        let saved = saver?.load()
        var history = saved?.history ?? NavigationHistory(start: open ?? .homeDirectory)
        if let open { history.visit(open) }
        state = BrowserState(history: history, persists: persists)
        fileTable = FileTableViewController(state: state, persists: persists)
        sidebar = SidebarViewController(persists: persists)
        split = SidebarSplit(sidebar: sidebar.view, content: fileTable.view, persists: persists)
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
            self?.bookmarkLocation()
            self?.saver?.scheduleSave()
            self?.showLocation()
            self?.fileTable.update()
            self?.showItemCount()
        }
        state.onReveal = { [weak self] in self?.fileTable.select($0) }
        state.onBrokenLink = { [weak self] in self?.showBrokenLinkAlert() }
        fileTable.confirmOpen = { [weak self] in self?.confirmOpening($0, proceed: $1) }
        setUpStatusBar()
        setUpCommands()
        if let bench = BenchProbe() {
            bench.navigate = { [weak state] in state?.navigate(to: $0) }
            state.onListed = { [weak window] detailed in
                if let window { bench.listed(detailed: detailed, in: window) }
            }
        }
        saver?.snapshot = { [weak self] in self?.windowState }
        fileTable.onScroll = { [weak saver] in saver?.scheduleSave() }
        if let saved, open == nil {
            bookmark = (saved.path, saved.bookmark)
            resume(saved)
        } else {
            bookmarkLocation()
            saver?.scheduleSave()
            state.reload()
        }
        loadRootName()
    }

    // MARK: - Where we were

    private func resume(_ saved: WindowState) {
        // Kept from the start, so that quitting before the folder is listed loses nothing.
        fileTable.restore(saved)
        let home = URL.homeDirectory
        // Detached, so that it starts while the main thread is still busy launching.
        let resolution = Task.detached(priority: .userInitiated) {
            WindowState.resolveFolder(path: saved.path, bookmark: saved.bookmark, home: home)
        }
        Task {
            let resolution = await resolution.value
            let folder = URL(filePath: saved.path, directoryHint: .isDirectory)
            guard state.history.current.lexicalPath == folder.lexicalPath else { return }
            var place: WindowState? = saved
            switch resolution {
            case .saved: break
            case .moved(let url): place?.relocate(from: folder, to: url)
            case .fallback: place = nil
            }
            fileTable.restore(place)
            state.resume(resolution, of: folder)
        }
    }

    private var windowState: WindowState {
        let place = fileTable.place
        let path = state.history.current.lexicalPath
        return WindowState(
            history: state.history, bookmark: bookmark?.path == path ? bookmark?.data : nil,
            selection: place.selection, scroll: place.scroll
        )
    }

    private func bookmarkLocation() {
        let folder = state.history.current
        let path = folder.lexicalPath
        guard saver != nil, bookmark?.path != path else { return }
        bookmark = (path, nil)
        Task {
            let data = await Self.bookmarkData(of: folder)
            guard bookmark?.path == path else { return }
            bookmark = (path, data)
            saver?.scheduleSave()
        }
    }

    @concurrent private static func bookmarkData(of folder: URL) async -> Data? {
        try? folder.bookmarkData()
    }

    /// Writes where we are now, without waiting.
    func saveState() {
        saver?.saveNow()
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

    private func setUpStatusBar() {
        sizer.onChange = { [weak self] in self?.statusBar.showSelection($0) }
        fileTable.onSelectionChange = { [weak self] in
            guard let self else { return }
            sizer.show($0, isUsers: fileTable.isSelectionUsers)
            saver?.scheduleSave()
        }
        // Before `onChange`, so the free space is read at the new path.
        volumes.onRename = { [weak self] in self?.state.relocate(from: $0, to: $1) }
        volumes.onChange = { [weak self] _ in
            self?.statusBar.refreshFreeSpace()
            self?.addressBar.reread()
        }
    }

    private func showItemCount() {
        // Nothing to count until something has been listed.
        if state.listedFolder != nil { statusBar.showItemCount(state.items.count) }
    }

    private func setUpCommands() {
        sidebar.onSelect = { [weak self] in self?.state.navigate(to: $0) }
        sidebar.onClick = { [weak self] in self?.fileTable.focus() }
        // Keys must not go on reaching a sidebar that is out of sight.
        split.onCollapse = { [weak self] in
            guard let self, !addressBar.isEditing else { return }
            fileTable.focus()
        }
        navBar.onToggleSidebar = { [weak self] in self?.split.toggle() }
        navBar.onBack = { [weak self] in self?.state.goBack() }
        navBar.onForward = { [weak self] in self?.state.goForward() }
        navBar.onUp = { [weak self] in self?.state.goUp() }
        navBar.onSelectRecent = { [weak self] in self?.state.navigate(to: $0) }

        addressBar.onNavigate = { [weak self] in self?.state.navigate(to: $0) }
        addressBar.onRevealFile = { [weak self] in self?.state.reveal($0) }
        addressBar.onFocusContent = { [weak self] in self?.fileTable.focus() }
        addressBar.showsHidden = { [weak self] in self?.state.showHidden ?? false }
        fileTable.holdsFocusElsewhere = { [weak self] in
            guard let self else { return false }
            return addressBar.isEditing || sidebar.keepsFocus
        }

        dispatcher.handlers = [
            .goBack: { [weak self] in self?.state.goBack() },
            .goForward: { [weak self] in self?.state.goForward() },
            .goUp: { [weak self] in self?.state.goUp() },
            .openSelection: { [weak self] in self?.fileTable.openSelection() },
            .editAddress: { [weak self] in self?.addressBar.beginEditing() },
            .refresh: { [weak self] in
                // What is deep inside a selected folder may have changed, so add it up again.
                self?.sizer.forget()
                self?.fileTable.willRefresh()
                self?.state.reload()
                self?.statusBar.refreshFreeSpace()
            },
            .toggleSidebar: { [weak self] in self?.split.toggle() },
            .toggleHiddenFiles: { [weak self] in self?.state.showHidden.toggle() },
        ]
        dispatcher.isAvailable = { [weak self] command in
            command != .openSelection || self?.fileTable.isFocused == true
        }
        dispatcher.worksWhileTyping = { [weak self] command in
            command == .editAddress && self?.addressBar.isEditing == false
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window else { return event }
            // A Return still held from opening must not press a sheet's default button.
            if event.isARepeat, let sheet = window.attachedSheet, event.window === sheet,
               [36, 76].contains(event.keyCode) {
                return nil
            }
            // Not ours if it goes to another window, or to a sheet on this one.
            guard event.window === window else { return event }
            let isTextInput = window.firstResponder is NSText
            return dispatcher.handle(event, firstResponderIsTextInput: isTextInput) ? nil : event
        }
    }

    // MARK: - View menu

    @objc func toggleHiddenFiles(_ sender: Any?) {
        dispatcher.handlers[.toggleHiddenFiles]?()
    }

    @objc func toggleSidebarPane(_ sender: Any?) {
        dispatcher.handlers[.toggleSidebar]?()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleHiddenFiles): menuItem.state = state.showHidden ? .on : .off
        case #selector(toggleSidebarPane): menuItem.title = split.isCollapsed ? "Show Sidebar" : "Hide Sidebar"
        default: break
        }
        return true
    }

    func windowDidBecomeKey(_ notification: Notification) {
        statusBar.setRefreshesPeriodically(true)
    }

    func windowDidResignKey(_ notification: Notification) {
        statusBar.setRefreshesPeriodically(false)
    }

    func windowWillClose(_ notification: Notification) {
        saveState()
        statusBar.setRefreshesPeriodically(false)
        sizer.cancel()
        state.stopWatching()
        sidebar.stopWatching()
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

    private func confirmOpening(_ count: Int, proceed: @escaping () -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Open \(count) items?"
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { proceed() }
        }
    }

    private func showLocation() {
        let folder = state.history.current
        // Display names need a metadata fetch, which the main thread must not do.
        let title = folder.folderTitle(rootName: navBar.rootName)
        window?.title = title
        tabStrip.title = title
        addressBar.show(folder)
        sidebar.highlight(folder)
        statusBar.show(folder)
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

        for view in [tabStrip, navBar, content, statusBar] {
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

        content.contentView = split.view

        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: navBar.bottomAnchor),
            tabStrip.topAnchor.constraint(equalTo: root.topAnchor),
            tabStrip.heightAnchor.constraint(equalToConstant: 36),
            navBar.topAnchor.constraint(equalTo: tabStrip.bottomAnchor),
            navBar.heightAnchor.constraint(equalToConstant: 40),
            content.topAnchor.constraint(equalTo: navBar.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 22),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        // The divider can only be placed once the split view has its size.
        root.layoutSubtreeIfNeeded()
        split.restore()
    }
}
