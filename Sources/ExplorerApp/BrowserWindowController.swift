import AppKit
import ExplorerCore

/// Knows whether it has been closed, which a window out of sight does not tell by itself.
final class BrowserWindow: NSWindow {
    private(set) var isClosed = false

    override func close() {
        isClosed = true
        super.close()
    }
}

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
    private let operations: OperationsController
    private let keepAwake: KeepAwake
    private let templates: TemplatesMenu?
    private let terminal: TerminalLauncher
    private var isShowingAlert = false
    /// Told once the window has closed; the app goes on without it.
    var onClose: (() -> Void)?
    /// Nil if where we are is neither restored nor saved.
    private let saver: WindowStateSaver?
    /// The bookmark of the folder at `path`, made off the main thread as soon as we are there.
    private var bookmark: (path: String, data: Data?)?

    /// Starts in `open`, or else where the last run left off, or else at home.
    init(
        open: URL?, persists: Bool, operations: OperationsController, keepAwake: KeepAwake,
        saver: WindowStateSaver? = nil,
        templates: TemplatesMenu? = nil, terminal: TerminalLauncher = TerminalLauncher()
    ) {
        self.templates = templates
        self.terminal = terminal
        self.saver = saver
        self.operations = operations
        self.keepAwake = keepAwake
        let saved = saver?.load()
        var history = saved?.history ?? NavigationHistory(start: open ?? .homeDirectory)
        if let open { history.visit(open) }
        state = BrowserState(history: history, persists: persists)
        fileTable = FileTableViewController(state: state, persists: persists)
        sidebar = SidebarViewController(persists: persists)
        split = SidebarSplit(sidebar: sidebar.view, content: fileTable.view, persists: persists)
        navBar = NavBarView(addressBar: addressBar)
        let window = BrowserWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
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
        state.onOpenFailed = { [weak self] in self?.showOpenFailedAlert($0) }
        setUpFileOperations()
        setUpClipboardAndMenus()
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
        let resolving = Task.detached(priority: .userInitiated) {
            WindowState.resolveFolder(path: saved.path, bookmark: saved.bookmark, home: home)
        }
        state.resume(resolving) { [weak self] resolution in
            var place: WindowState? = saved
            switch resolution {
            case .saved: break
            case .moved(let url): place?.relocate(from: URL(filePath: saved.path, directoryHint: .isDirectory), to: url)
            case .fallback: place = nil
            }
            self?.fileTable.restore(place)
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
        fileTable.saveViews()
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
        if state.listedFolder != nil {
            statusBar.showItemCount(state.listingError == nil ? state.items.count : nil)
        }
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
                self?.fileTable.forgetSizes()
                self?.fileTable.willRefresh()
                self?.state.reload()
                self?.statusBar.refreshFreeSpace()
            },
            .toggleSidebar: { [weak self] in self?.split.toggle() },
            .toggleHiddenFiles: { [weak self] in
                // The user's own doing, like a refresh: what is left of their selection is theirs.
                self?.fileTable.willRefresh()
                self?.state.showHidden.toggle()
            },
            .moveToTrash: { [weak self] in self?.withTarget { self?.operations.moveToTrash($0) } },
            .deletePermanently: { [weak self] in self?.withTarget { self?.operations.deletePermanently($0) } },
            .duplicate: { [weak self] in self?.withTarget { self?.operations.duplicate($0) } },
            .rename: { [weak self] in self?.withTarget { self?.operations.rename($0) } },
            .newFolder: { [weak self] in self?.withTarget { self?.operations.newFolder($0) } },
            .newTextDocument: { [weak self] in self?.withTarget { self?.operations.newTextDocument($0) } },
            .compress: { [weak self] in self?.compress(.zip) },
            .extract: { [weak self] in self?.withTarget { self?.operations.extract($0) } },
            .mergeInto: { [weak self] in self?.withTarget { self?.operations.mergeInto($0) } },
            .undo: { [weak self] in self?.withTarget { self?.operations.undo($0) } },
            .redo: { [weak self] in self?.withTarget { self?.operations.redo($0) } },
            .copy: { [weak self] in self?.withTarget { self?.operations.copy($0) } },
            .cut: { [weak self] in self?.withTarget { self?.operations.cut($0) } },
            .paste: { [weak self] in self?.withTarget { self?.operations.paste($0) } },
            .pasteMove: { [weak self] in self?.withTarget { self?.operations.paste($0, move: true) } },
            .invertSelection: { [weak self] in self?.fileTable.invertSelection() },
            .openTerminal: { [weak self] in self?.openTerminalHere() },
            .keepAwake: { [weak self] in self?.keepAwake.toggle() },
        ]
        dispatcher.isAvailable = { [weak self] in self?.isAvailable($0) ?? false }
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

    private func showKeepAwake() {
        navBar.update(keepAwake)
        statusBar.showAwake(keepAwake.isOn)
    }

    // MARK: - File operations

    private var target: OperationsTarget? {
        window.map { OperationsTarget(window: $0, table: fileTable, state: state) }
    }

    private func withTarget(_ work: (OperationsTarget) -> Void) {
        if let target { work(target) }
    }

    private func setUpFileOperations() {
        // The app's, not the window's: a new window shows it as it stands.
        keepAwake.onChange = { [weak self] in self?.showKeepAwake() }
        showKeepAwake()
        operations.onBusyChange = { [weak statusBar] in statusBar?.showWorking($0) }
        fileTable.onRename = { [weak self] url, typed in
            self?.withTarget { self?.operations.applyRename($0, of: url, to: typed) }
        }
        fileTable.onUndo = { [weak self] in self?.withTarget { self?.operations.undo($0) } }
        fileTable.onRedo = { [weak self] in self?.withTarget { self?.operations.redo($0) } }
        fileTable.undoTitle = { [weak operations] in operations?.undoTitle }
        fileTable.redoTitle = { [weak operations] in operations?.redoTitle }
    }

    /// Whether a command makes sense right now. Those on the selected files need the table to have
    /// focus, and those not yet built are never available.
    private func isAvailable(_ command: Command) -> Bool {
        switch command {
        case .openSelection:
            fileTable.isFocused
        // Under a sheet the table keeps focus, and the menu's keys would still reach it.
        case .moveToTrash, .deletePermanently, .duplicate, .rename, .undo, .redo:
            fileTable.isFocused && window?.attachedSheet == nil
        case .copy, .cut:
            canActOnSelection
        case .paste, .pasteMove:
            fileTable.isFocused && window?.attachedSheet == nil && fileTable.isListingCurrent
                && operations.clipboard.hasFiles
        case .invertSelection:
            fileTable.isFocused && window?.attachedSheet == nil && fileTable.isListingCurrent && fileTable.hasItems
        case .openTerminal:
            fileTable.isListingCurrent && !(window?.firstResponder is NSText) && window?.attachedSheet == nil
        case .newFolder, .newTextDocument:
            fileTable.isListingCurrent && !(window?.firstResponder is NSText) && window?.attachedSheet == nil
        case .compress:
            canActOnSelection
        case .extract:
            canActOnSelection && fileTable.selectedItems.count == 1
                && fileTable.selectedItems.allSatisfy { !$0.isDirectory && ArchiveService.isArchive($0.url) }
        case .mergeInto:
            canActOnSelection && (1...2).contains(fileTable.selectedItems.count)
                && fileTable.selectedItems.allSatisfy { $0.isDirectory && !$0.isSymlink }
        default:
            true
        }
    }

    private var canActOnSelection: Bool {
        fileTable.isFocused && window?.attachedSheet == nil && fileTable.isListingCurrent
            && !fileTable.selectedItems.isEmpty
    }

    private func compress(_ format: ArchiveFormat) {
        withTarget { operations.compress($0, format: format) }
    }

    // MARK: - Clipboard and context menus

    private func setUpClipboardAndMenus() {
        let clipboard = operations.clipboard
        fileTable.isCut = { [weak clipboard] in clipboard?.isCut($0) ?? false }
        clipboard.onCutChange = { [weak fileTable] in fileTable?.redrawCut() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshClipboard), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        let drop: (FileDrop.Plan) -> Void = { [weak self] plan in
            self?.withTarget { self?.operations.drop(plan, $0) }
        }
        fileTable.onDrop = drop
        sidebar.onDrop = drop
        addressBar.onDrop = drop
        fileTable.onEscape = { [weak clipboard] in clipboard?.endCut() }
        fileTable.onCommand = { [weak self] in self?.run($0) }
        fileTable.canRun = { [weak self] in self?.isAvailable($0) ?? false }
        fileTable.makeContextMenu = { [weak self] items in
            guard let self else { return nil }
            let builder = contextMenuBuilder
            let current = state.history.current
            return items.isEmpty ? builder.backgroundMenu(in: current) : builder.itemMenu(for: items, in: current)
        }
        addressBar.onOpenTerminal = { [weak self] in self?.openTerminal($0) }
        addressBar.onCopyPath = { [weak self] in self?.copyPaths([$0], quoted: true) }
        NSApp.registerServicesMenuSendTypes([.fileURL], returnTypes: [])
    }

    @objc private func refreshClipboard() {
        operations.clipboard.refresh()
    }

    private var contextMenuBuilder: ContextMenuBuilder {
        ContextMenuBuilder(
            run: { [weak self] in self?.run($0) },
            isAvailable: { [weak self] command in
                guard let self else { return false }
                // These take something away, so only what the user selected will do.
                let removes: [Command] = [.moveToTrash, .deletePermanently, .mergeInto, .cut]
                return isAvailable(command) && !(removes.contains(command) && !fileTable.isSelectionUsers)
            },
            compress: { [weak self] format in if self?.isAvailable(.compress) == true { self?.compress(format) } },
            canPaste: { [weak self] in self?.operations.clipboard.hasFiles ?? false },
            paste: { [weak self] folder in self?.withTarget { self?.operations.paste($0, into: folder) } },
            openTerminal: { [weak self] in self?.openTerminal($0) },
            openWith: { [weak self] in self?.open($0, with: $1) },
            chooseApplication: { [weak self] in self?.chooseApplication(for: $0) },
            addToFavorites: { [weak self] in self?.sidebar.addToFavorites($0) },
            copyPaths: { [weak self] in self?.copyPaths($0, quoted: $1) },
            newMenu: { [weak self] in self?.templates?.contextMenu() ?? NSMenu() },
            sort: { [weak self] in self?.state.sort ?? FileSortDescriptor(key: .name, ascending: true, foldersFirst: true) },
            setSort: { [weak self] in self?.fileTable.sort(by: $0) },
            showsHidden: { [weak self] in self?.state.showHidden ?? false },
            tagChoices: { [weak self] in self?.fileTable.tagChoices ?? [] },
            toggleTag: { [weak self] tag, urls in
                self?.withTarget { self?.operations.toggleTag(tag, on: urls, $0) }
            }
        )
    }

    /// The one folder the user has selected, else the current one.
    private func openTerminalHere() {
        let selected = fileTable.selectedItems
        let folder = fileTable.isSelectionUsers && selected.count == 1 && selected[0].isDirectory
            ? selected[0].url : state.history.current
        openTerminal(folder)
    }

    private func openTerminal(_ folder: URL) {
        terminal.open(folder) { [weak self] in self?.showAlert("The terminal can't be opened.", $0) }
    }

    private func copyPaths(_ urls: [URL], quoted: Bool) {
        let paths = urls.map { quoted ? "\"\($0.lexicalPath)\"" : $0.lexicalPath }
        let pasteboard = operations.clipboard.pasteboard
        pasteboard.clearContents()
        pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
        operations.clipboard.refresh()
    }

    private func open(_ files: [URL], with application: URL) {
        NSWorkspace.shared.open(
            files, withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()
        ) { [weak self] _, error in
            guard let message = error?.localizedDescription else { return }
            Task { @MainActor in self?.showAlert("The items can't be opened.", message) }
        }
    }

    private func chooseApplication(for files: [URL]) {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.allowedContentTypes = [.application]
        panel.prompt = "Open"
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let application = panel.url { self?.open(files, with: application) }
        }
    }

    private func showAlert(_ message: String, _ detail: String) {
        guard !isShowingAlert, let window else { return }
        isShowingAlert = true
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.beginSheetModal(for: window) { [weak self] _ in self?.isShowingAlert = false }
    }

    private func run(_ command: Command) {
        if isAvailable(command) { dispatcher.handlers[command]?() }
    }

    @objc func menuNewFolder(_ sender: Any?) { run(.newFolder) }
    @objc func menuNewTextDocument(_ sender: Any?) { run(.newTextDocument) }
    @objc func menuPasteMove(_ sender: Any?) { run(.pasteMove) }
    @objc func menuInvertSelection(_ sender: Any?) { run(.invertSelection) }
    @objc func menuOpenTerminal(_ sender: Any?) { run(.openTerminal) }
    @objc func menuNewFromTemplate(_ sender: NSMenuItem) {
        guard let template = sender.representedObject as? URL, isAvailable(.newTextDocument) else { return }
        withTarget { operations.newFile(from: template, $0) }
    }

    @objc func menuOpenTemplates(_ sender: NSMenuItem) {
        guard let directory = sender.representedObject as? URL, window?.attachedSheet == nil,
              !fileTable.isRenaming else { return }
        Task {
            // Made again if it has gone.
            _ = await TemplatesMenu.read(directory)
            state.navigate(to: directory)
        }
    }

    @objc func menuDuplicate(_ sender: Any?) { run(.duplicate) }
    @objc func menuRename(_ sender: Any?) { run(.rename) }
    @objc func menuMoveToTrash(_ sender: Any?) { run(.moveToTrash) }
    @objc func menuDeletePermanently(_ sender: Any?) { run(.deletePermanently) }
    @objc func menuCompressZip(_ sender: Any?) { if isAvailable(.compress) { compress(.zip) } }
    @objc func menuCompress7z(_ sender: Any?) { if isAvailable(.compress) { compress(.sevenZip) } }
    @objc func menuExtract(_ sender: Any?) { run(.extract) }
    @objc func menuMergeInto(_ sender: Any?) { run(.mergeInto) }

    private static let menuCommands: [Selector: Command] = [
        #selector(menuNewFolder): .newFolder, #selector(menuNewFromTemplate): .newTextDocument,
        #selector(menuDuplicate): .duplicate, #selector(menuRename): .rename,
        #selector(menuMoveToTrash): .moveToTrash, #selector(menuDeletePermanently): .deletePermanently,
        #selector(menuCompressZip): .compress, #selector(menuCompress7z): .compress,
        #selector(menuExtract): .extract, #selector(menuMergeInto): .mergeInto,
        #selector(menuNewTextDocument): .newTextDocument, #selector(menuPasteMove): .pasteMove,
        #selector(menuInvertSelection): .invertSelection, #selector(menuOpenTerminal): .openTerminal,
    ]

    // MARK: - View menu

    @objc func toggleAllSizes(_ sender: Any?) { fileTable.toggleSizes() }
    @objc func toggleProjectBadges(_ sender: Any?) { fileTable.toggleBadges() }
    @objc func toggleItemCheckBoxes(_ sender: Any?) { fileTable.toggleCheckBoxes() }
    @objc func applyViewToAllFolders(_ sender: Any?) { fileTable.applyViewToAll() }
    @objc func resetFolderView(_ sender: Any?) { fileTable.resetView() }

    @objc func toggleHiddenFiles(_ sender: Any?) {
        dispatcher.handlers[.toggleHiddenFiles]?()
    }

    @objc func toggleSidebarPane(_ sender: Any?) {
        dispatcher.handlers[.toggleSidebar]?()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleHiddenFiles): menuItem.state = state.showHidden ? .on : .off
        case #selector(toggleAllSizes): menuItem.state = fileTable.calculatesSizes ? .on : .off
        case #selector(toggleProjectBadges): menuItem.state = fileTable.showsBadges ? .on : .off
        case #selector(toggleItemCheckBoxes): menuItem.state = fileTable.showsCheckBoxes ? .on : .off
        case #selector(toggleSidebarPane): menuItem.title = split.isCollapsed ? "Show Sidebar" : "Hide Sidebar"
        default:
            if let action = menuItem.action, let command = Self.menuCommands[action] {
                let needsSelection = ![.newFolder, .newTextDocument, .pasteMove, .invertSelection, .openTerminal]
                    .contains(command)
                // These take something away, so only what the user selected will do.
                let removes = [.moveToTrash, .deletePermanently, .mergeInto].contains(command)
                return isAvailable(command) && !(needsSelection && fileTable.selectedItems.isEmpty)
                    && !(removes && !fileTable.isSelectionUsers)
            }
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
        fileTable.stopReading()
        NotificationCenter.default.removeObserver(self, name: NSApplication.didBecomeActiveNotification, object: nil)
        saveState()
        statusBar.setRefreshesPeriodically(false)
        sizer.cancel()
        state.stopWatching()
        sidebar.stopWatching()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        saver?.snapshot = nil
        onClose?()
    }

    /// One alert, however many broken links were opened at once.
    private func showBrokenLinkAlert() {
        guard !isShowingAlert, let window else { return }
        isShowingAlert = true
        let alert = NSAlert()
        alert.messageText = "The item can't be opened because the original can't be found."
        alert.beginSheetModal(for: window) { [weak self] _ in self?.isShowingAlert = false }
    }

    private func showOpenFailedAlert(_ item: FileItem) {
        guard !isShowingAlert, let window else { return }
        isShowingAlert = true
        let alert = NSAlert()
        alert.messageText = "\u{201C}\(item.name)\u{201D} can't be opened."
        alert.informativeText = "No application could open it."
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
