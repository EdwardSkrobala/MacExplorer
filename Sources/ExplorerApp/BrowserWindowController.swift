import AppKit
import ExplorerCore
import QuickLookUI

/// Knows whether it has been closed, which a window out of sight does not tell by itself.
final class BrowserWindow: NSWindow {
    private(set) var isClosed = false

    override func close() {
        isClosed = true
        super.close()
    }
}

/// A file as Quick Look sees it: the URL to preview, and the display name as its title.
private final class QuickLookItem: NSObject, QLPreviewItem {
    let previewItemURL: URL
    let previewItemTitle: String?

    init(_ item: FileItem) {
        previewItemURL = item.url
        previewItemTitle = item.name
        super.init()
    }
}

/// The window shell: tab strip, nav row, content (sidebar beside file table) and status bar,
/// top to bottom.
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation,
    @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    private let tabStrip = TabStripView()
    private let content = NSBox()
    private let addressBar = AddressBarView()
    private let navBar: NavBarView
    private let dispatcher = CommandDispatcher(bindings: .defaults)
    private var keyMonitor: Any?
    private var model: TabModel
    /// Those of the tabs that have been shown or moved here; the others are made when first shown.
    private var contents: [UUID: TabContent] = [:]
    /// The selected tab's, set before anything asks for it.
    private var shown: TabContent!
    /// The active pane's, as is everything that commands act on.
    private var state: BrowserState { shown.state }
    private var fileTable: FileTableViewController { shown.table }
    private var activeAddressBar: AddressBarView { shown.isSplit ? shown.active.addressBar : addressBar }
    private var mouseMonitor: Any?
    private let tableHolder = NSView()
    private let sidebar: SidebarViewController
    private let split: SidebarSplit
    private let statusBar = StatusBarView()
    private let sizer = SelectionSizer()
    private let volumes = VolumeMonitor()
    private unowned let manager: WindowManager
    private var operations: OperationsController { manager.operations }
    private var keepAwake: KeepAwake { manager.keepAwake }
    private var templates: TemplatesMenu? { manager.templates }
    private var terminal: TerminalLauncher { manager.terminal }
    private var isShowingAlert = false
    /// The item being previewed, kept so the panel can follow the selection while it is open.
    private var previewItem: QuickLookItem?
    init(manager: WindowManager, tabs: TabModel, contents: [TabContent]) {
        self.manager = manager
        model = tabs
        sidebar = SidebarViewController(persists: manager.persists)
        split = SidebarSplit(sidebar: sidebar.view, content: tableHolder, persists: manager.persists)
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
        // The tab strip moves it; see there.
        window.isMovable = false
        window.minSize = NSSize(width: 640, height: 400)
        super.init(window: window)
        shouldCascadeWindows = false
        window.delegate = self

        layoutViews(in: window)
        for content in contents {
            self.contents[content.id] = content
            wire(content)
        }
        setUpStrip()
        setUpClipboardAndMenus()
        setUpStatusBar()
        setUpCommands()
        showKeepAwake()
        showWorking(operations.runningCount > 0)
    }

    // MARK: - Tabs

    var tabCount: Int { model.tabs.count }
    var tabIDs: [UUID] { model.tabs.map(\.id) }

    /// Puts the selected tab's list in the window, watching its folder and no other.
    func showActiveTab(bench: BenchProbe? = nil) {
        guard let tab = model.active, let window else { return }
        let content = contents[tab.id] ?? {
            let new = TabContent(tab: tab, history: nil, persists: manager.persists, views: manager.views)
            contents[tab.id] = new
            wire(new)
            return new
        }()
        guard content !== shown else { return showLocation() }
        let previous = shown
        if let previous {
            window.makeFirstResponder(nil)
            previous.panes.forEach {
                $0.table.leaveScreen()
                $0.state.suspend()
            }
            previous.view.removeFromSuperview()
        }
        shown = content
        let view = content.view
        view.frame = tableHolder.bounds
        view.autoresizingMask = [.width, .height]
        tableHolder.addSubview(view)
        if let previous {
            // App-wide settings, which each pane keeps a copy of.
            content.panes.forEach { adoptSettings(of: previous.active, to: $0) }
        }
        if let bench {
            bench.navigate = { [weak state = content.state] in state?.navigate(to: $0) }
            content.state.onListed = { [weak window] detailed in
                if let window { bench.listed(detailed: detailed, in: window) }
            }
        }
        content.panes.forEach(show)
        showPanes()
        showLocation()
        showItemCount()
        sizer.forget()
        sizer.show(content.table.selectedItems, isUsers: content.table.isSelectionUsers)
        content.table.focus()
        syncQuickLook()
        manager.scheduleSave()
    }

    /// Lists and watches a pane that is coming into sight.
    private func show(_ pane: Pane) {
        if pane.isStarted {
            pane.state.activate()
            pane.table.update()
            pane.table.redrawCut()
        } else {
            pane.state.activate(reloading: false)
            pane.start()
        }
        pane.addressBar.show(pane.state.history.current)
        bookmarkLocation(of: pane)
    }

    private func adoptSettings(of other: Pane, to pane: Pane) {
        guard other !== pane else { return }
        // Suspended, so that nothing is listed before it is shown.
        let wasSuspended = pane.state.isSuspended
        pane.state.suspend()
        pane.state.defaultSort = other.state.defaultSort
        pane.state.showHidden = other.state.showHidden
        pane.table.adoptViewOptions(from: other.table)
        // One not yet started stays so until `show`, which lists it from where it was.
        if !wasSuspended && pane.isStarted { pane.state.activate() }
    }

    /// Everything a tab's panes tell or ask the window.
    private func wire(_ content: TabContent) {
        content.panes.forEach { wire($0, of: content) }
        content.onRatioChange = { [weak self] in self?.manager.scheduleSave() }
    }

    private func wire(_ pane: Pane, of content: TabContent) {
        let state = pane.state
        let table = pane.table
        let isActive: (TabContent, Pane) -> Bool = { [weak self] content, pane in
            content === self?.shown && pane === content.active
        }
        state.onChange = { [weak self, weak content, weak pane] in
            guard let self, let content, let pane else { return }
            bookmarkLocation(of: pane)
            manager.scheduleSave()
            if pane.table.isViewLoaded { pane.table.update() }
            pane.addressBar.show(pane.state.history.current)
            if isActive(content, pane) {
                showLocation()
                showItemCount()
            } else {
                showStrip()
            }
        }
        state.onReveal = { [weak table] in table?.select($0) }
        state.onBrokenLink = { [weak self] in self?.showBrokenLinkAlert() }
        state.onOpenFailed = { [weak self] in self?.showOpenFailedAlert($0) }
        table.confirmOpen = { [weak self] in self?.confirmOpening($0, proceed: $1) }
        table.onSelectionChange = { [weak self, weak content, weak pane] in
            guard let self, let content, let pane, isActive(content, pane) else { return }
            sizer.show($0, isUsers: pane.table.isSelectionUsers)
            manager.scheduleSave()
            syncQuickLook()
        }
        table.onFocus = { [weak self, weak content, weak pane] in
            guard let self, let content, let pane, content === shown else { return }
            activate(pane)
        }
        table.onScroll = { [weak self] in self?.manager.scheduleSave() }
        // A listing in the other pane must not take the focus, and with it the keys.
        table.holdsFocusElsewhere = { [weak self, weak content, weak pane] in
            guard let self, let content, let pane else { return false }
            return pane !== content.active || addressBar.isEditing || content.active.addressBar.isEditing
                || sidebar.keepsFocus
        }
        // What a tab asks for acts in that tab.
        let act: (@escaping (OperationsTarget) -> Void) -> Void = { [weak self, weak state, weak table] work in
            guard let window = self?.window, let state, let table else { return }
            work(OperationsTarget(window: window, table: table, state: state))
        }
        let operations = operations
        table.onRename = { url, typed in act { operations.applyRename($0, of: url, to: typed) } }
        table.onUndo = { act { operations.undo($0) } }
        table.onRedo = { act { operations.redo($0) } }
        table.undoTitle = { [weak operations] in operations?.undoTitle }
        table.redoTitle = { [weak operations] in operations?.redoTitle }
        let clipboard = operations.clipboard
        table.isCut = { [weak clipboard] in clipboard?.isCut($0) ?? false }
        table.onDrop = { plan in act { operations.drop(plan, $0) } }
        table.onEscape = { [weak clipboard] in clipboard?.endCut() }
        table.onCommand = { [weak self] in self?.run($0) }
        table.canRun = { [weak self] in self?.isAvailable($0) ?? false }
        let bar = pane.addressBar
        bar.onNavigate = { [weak state] in state?.navigate(to: $0) }
        bar.onRevealFile = { [weak state] in state?.reveal($0) }
        bar.onFocusContent = { [weak table] in table?.focus() }
        bar.showsHidden = { [weak state] in state?.showHidden ?? false }
        bar.onDrop = { plan in act { operations.drop(plan, $0) } }
        bar.onOpenTerminal = { [weak self] in self?.openTerminal($0) }
        bar.onCopyPath = { [weak self] in self?.copyPaths([$0], quoted: true) }
        table.makeContextMenu = { [weak self] items in
            guard let self else { return nil }
            let builder = contextMenuBuilder
            let current = shown.state.history.current
            return items.isEmpty ? builder.backgroundMenu(in: current) : builder.itemMenu(for: items, in: current)
        }
        table.onOpenInTab = { [weak self] in self?.openTab($0) }
        table.onOpenInWindow = { [weak self] in self?.manager.newWindow(at: $0) }
    }

    /// A folder opened in a new tab, which stays behind unless asked for.
    func openTab(_ folder: URL, activate: Bool = false) {
        model.insert(WindowManager.tab(at: folder), activate: activate)
        activate ? showActiveTab() : showStrip()
        manager.scheduleSave()
    }

    /// Adds a tab that was elsewhere or closed, and shows it.
    func insert(_ tab: Tab, content: TabContent?, at index: Int?) {
        model.insert(tab, at: index)
        if let content {
            contents[content.id] = content
            wire(content)
        }
        showActiveTab()
        showStrip()
    }

    /// Takes a tab out, leaving the window showing another if it has one.
    func detach(_ id: UUID) -> (Tab, TabContent?)? {
        syncPlaces()
        let content = contents[id]
        if content != nil, content === shown {
            window?.makeFirstResponder(nil)
            content?.panes.forEach { $0.table.leaveScreen() }
        }
        guard let tab = model.remove(id) else { return nil }
        contents[id] = nil
        content?.panes.forEach { $0.state.suspend() }
        if content != nil, content === shown, !model.tabs.isEmpty {
            showActiveTab()
        } else {
            showStrip()
        }
        manager.scheduleSave()
        return (tab, content)
    }

    func move(_ id: UUID, to index: Int) {
        model.move(id, to: index)
        showStrip()
        manager.scheduleSave()
    }

    private func closeTab(_ id: UUID) {
        guard window?.attachedSheet == nil, let tab = model[id] else { return }
        guard !tab.isPinned else { return NSSound.beep() }
        // The window goes with its last tab, and is recorded as a window.
        guard model.tabs.count > 1 else {
            window?.close()
            return
        }
        if let (closedTab, _) = detach(id) { manager.record(.tab(closedTab)) }
    }

    private func select(_ change: (inout TabModel) -> Void) {
        guard window?.attachedSheet == nil else { return }
        change(&model)
        showActiveTab()
        showStrip()
    }

    private func duplicate(_ id: UUID) {
        guard window?.attachedSheet == nil else { return }
        syncPlaces()
        let history = contents[id]?.state.history
        guard let copy = model.duplicate(id) else { return }
        if let history {
            let content = TabContent(tab: copy, history: history, persists: manager.persists, views: manager.views)
            contents[copy.id] = content
            wire(content)
        }
        showActiveTab()
        showStrip()
    }

    private func setUpStrip() {
        tabStrip.onSelect = { [weak self] id in
            if self?.model.active?.id != id { self?.select { $0.select(id) } }
        }
        tabStrip.onClose = { [weak self] in self?.closeTab($0) }
        tabStrip.onNew = { [weak self] in self?.run(.newTab) }
        tabStrip.onDragEnded = { [weak self] id, point in
            guard let self, window?.attachedSheet == nil else { return }
            manager.drop(id, from: self, at: point)
        }
        tabStrip.makeMenu = { [weak self] in self?.tabMenu($0) }
    }

    private func tabMenu(_ id: UUID) -> NSMenu? {
        guard window?.attachedSheet == nil, let tab = model[id] else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionMenuItem("Duplicate Tab") { [weak self] in self?.duplicate(id) })
        menu.addItem(ActionMenuItem(tab.isPinned ? "Unpin Tab" : "Pin Tab") { [weak self] in
            self?.model.setPinned(!tab.isPinned, id)
            self?.showStrip()
            self?.manager.scheduleSave()
        })
        let colours = NSMenu()
        colours.autoenablesItems = false
        let choices: [(String, TabColorChoice)] = [("Automatic", .automatic)]
            + TabColor.allCases.map { ($0.name, .manual($0)) } + [("None", .off)]
        for (title, choice) in choices {
            let item = ActionMenuItem(title) { [weak self] in
                self?.model.setColor(choice, id)
                self?.showStrip()
                self?.manager.scheduleSave()
            }
            item.state = tab.color == choice ? .on : .off
            colours.addItem(item)
        }
        menu.addItem(withTitle: "Colour", action: nil, keyEquivalent: "").submenu = colours
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Close Tab", enabled: !tab.isPinned) { [weak self] in self?.closeTab(id) })
        let others = model.tabs.contains { $0.id != id && !$0.isPinned }
        menu.addItem(ActionMenuItem("Close Other Tabs", enabled: others) { [weak self] in
            guard let self else { return }
            for other in model.tabs where other.id != id && !other.isPinned { closeTab(other.id) }
            select { $0.select(id) }
        })
        return menu
    }

    private func folder(of tab: Tab) -> URL {
        let place = tab.split.flatMap { $0.isSecondActive ? $0.second : nil } ?? tab.place
        return contents[tab.id]?.state.history.current ?? URL(filePath: place.path, directoryHint: .isDirectory)
    }

    // MARK: - Panes

    /// Commands, the status bar and the outline go to `pane`. Its selection stays whoever's it was.
    private func activate(_ pane: Pane) {
        let previous = shown.active
        guard pane !== previous, shown.activate(pane) else { return }
        pane.state.defaultSort = previous.state.defaultSort
        showPanes()
        showLocation()
        showItemCount()
        sizer.forget()
        sizer.show(pane.table.selectedItems, isUsers: pane.table.isSelectionUsers)
        syncQuickLook()
        manager.scheduleSave()
    }

    /// The outline, and which address bar is in use.
    private func showPanes() {
        shown.showPanes()
        addressBar.isHidden = shown.isSplit
    }

    private func switchPane() {
        guard let other = shown.other else { return }
        activate(other)
        other.table.focus()
    }

    private func split(_ orientation: SplitState.Orientation) {
        guard window?.attachedSheet == nil else { return }
        window?.makeFirstResponder(nil)
        if let pane = shown.split(orientation, persists: manager.persists, views: manager.views) {
            wire(pane, of: shown)
            adoptSettings(of: shown.active, to: pane)
            show(pane)
        }
        showPanes()
        shown.table.focus()
        manager.scheduleSave()
    }

    private func closeOtherPane() {
        guard window?.attachedSheet == nil, shown.isSplit else { return }
        window?.makeFirstResponder(nil)
        if let pane = shown.unsplit() {
            pane.table.leaveScreen()
            pane.table.stopReading()
            pane.state.suspend()
        }
        showPanes()
        showLocation()
        shown.table.focus()
        manager.scheduleSave()
    }

    private func transfer(move: Bool) {
        guard let other = shown.other, other.table.isListingCurrent else { return }
        let folder = other.state.history.current
        withTarget { operations.transfer($0, to: folder, move: move) }
    }

    /// After a view option has been changed in the active pane.
    private func shareViewOptions() {
        if let other = shown.other { other.table.adoptViewOptions(from: fileTable) }
    }

    func showStrip() {
        tabStrip.show(model.tabs.map { tab in
            let folder = folder(of: tab)
            let color: TabColor? = switch tab.color {
            case .automatic: manager.automaticColor(for: folder)
            case .off: nil
            case .manual(let chosen): chosen
            }
            return TabStripItem(
                id: tab.id, title: folder.folderTitle(rootName: navBar.rootName), isPinned: tab.isPinned,
                color: color, isSelected: tab.id == model.active?.id
            )
        })
    }

    func stripContains(_ point: NSPoint) -> Bool { tabStrip.contains(screenPoint: point) }

    func stripIndex(at point: NSPoint, excluding id: UUID) -> Int { tabStrip.index(atScreen: point, excluding: id) }

    // MARK: - Where we were

    private func syncPlaces() {
        for (id, content) in contents {
            model.setPlace(content.place, id)
            model.setSplit(content.splitState, id)
        }
    }

    var snapshot: WorkspaceState.Window {
        syncPlaces()
        return .init(tabs: model, frame: window?.frame)
    }

    private func bookmarkLocation(of pane: Pane) {
        let folder = pane.state.history.current
        let path = folder.lexicalPath
        guard pane.bookmark?.path != path else { return }
        pane.bookmark = (path, nil)
        Task { [weak self, weak pane] in
            let data = await Self.bookmarkData(of: folder)
            guard let pane, pane.bookmark?.path == path else { return }
            pane.bookmark = (path, data)
            self?.manager.scheduleSave()
        }
    }

    @concurrent private static func bookmarkData(of folder: URL) async -> Data? {
        try? folder.bookmarkData()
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
        // Before `onChange`, so the free space is read at the new path.
        volumes.onRename = { [weak self] old, new in
            self?.contents.values.forEach { $0.relocate(from: old, to: new) }
        }
        volumes.onChange = { [weak self] _ in
            self?.statusBar.refreshFreeSpace()
            self?.addressBar.reread()
            self?.contents.values.forEach { $0.panes.forEach { $0.addressBar.reread() } }
        }
    }

    private func showItemCount() {
        // Nothing to count until something has been listed.
        statusBar.showItemCount(state.listedFolder != nil && state.listingError == nil ? state.items.count : nil)
    }

    private func setUpCommands() {
        sidebar.onSelect = { [weak self] in self?.state.navigate(to: $0) }
        sidebar.onClick = { [weak self] in self?.fileTable.focus() }
        // Keys must not go on reaching a sidebar that is out of sight.
        split.onCollapse = { [weak self] in
            guard let self, !activeAddressBar.isEditing else { return }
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
        dispatcher.handlers = [
            .goBack: { [weak self] in self?.state.goBack() },
            .goForward: { [weak self] in self?.state.goForward() },
            .goUp: { [weak self] in self?.state.goUp() },
            .openSelection: { [weak self] in self?.fileTable.openSelection() },
            .editAddress: { [weak self] in self?.activeAddressBar.beginEditing() },
            .switchPane: { [weak self] in self?.switchPane() },
            .copyToOtherPane: { [weak self] in self?.transfer(move: false) },
            .moveToOtherPane: { [weak self] in self?.transfer(move: true) },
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
                guard let self else { return }
                let shows = !state.showHidden
                for pane in shown.panes {
                    pane.table.willRefresh()
                    pane.state.showHidden = shows
                }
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
            .newTab: { [weak self] in self?.openTab(.homeDirectory, activate: true) },
            .closeTab: { [weak self] in if let id = self?.model.active?.id { self?.closeTab(id) } },
            .newWindow: { [weak self] in self?.manager.newWindow() },
            .nextTab: { [weak self] in self?.select { $0.selectNext() } },
            .previousTab: { [weak self] in self?.select { $0.selectPrevious() } },
            .reopenClosed: { [weak self] in self?.manager.reopenClosed() },
            .openInNewWindow: { [weak self] in
                if let folder = self?.fileTable.selectedFolder { self?.manager.newWindow(at: folder) }
            },
            .quickLook: { [weak self] in self?.toggleQuickLook() },
        ]
        let numbered: [Command] = [
            .goToTab1, .goToTab2, .goToTab3, .goToTab4, .goToTab5, .goToTab6, .goToTab7, .goToTab8, .goToLastTab,
        ]
        for (index, command) in numbered.enumerated() {
            dispatcher.handlers[command] = { [weak self] in self?.select { $0.selectNumber(index + 1) } }
        }
        dispatcher.isAvailable = { [weak self] in self?.isAvailable($0) ?? false }
        dispatcher.worksWhileTyping = { [weak self] command in
            if [.nextTab, .previousTab].contains(command) { return true }
            return command == .editAddress && self?.activeAddressBar.isEditing == false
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
        // A click anywhere in a pane, its address bar too, makes it the active one.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self, event.window === window, window?.attachedSheet == nil, shown.isSplit,
                  let pane = shown.pane(at: event.locationInWindow) else { return event }
            activate(pane)
            // A header, scroller or margin takes no focus: the keys would stay in the other pane.
            if shown.other?.table.isFocused == true { pane.table.focus() }
            return event
        }
    }

    func showKeepAwake() {
        navBar.update(keepAwake)
        statusBar.showAwake(keepAwake.isOn)
    }

    func showWorking(_ isWorking: Bool) { statusBar.showWorking(isWorking) }

    func redrawCut() { shown.panes.forEach { $0.table.redrawCut() } }

    // MARK: - File operations

    private var target: OperationsTarget? {
        window.map { OperationsTarget(window: $0, table: fileTable, state: state) }
    }

    private func withTarget(_ work: (OperationsTarget) -> Void) {
        if let target { work(target) }
    }

    /// Whether a command makes sense right now. Those on the selected files need the table to have
    /// focus, and those not yet built are never available.
    private func isAvailable(_ command: Command) -> Bool {
        switch command {
        case .openSelection:
            fileTable.isFocused
        case .switchPane:
            shown.isSplit && window?.attachedSheet == nil
        case .copyToOtherPane, .moveToOtherPane:
            shown.isSplit && canActOnSelection && shown.other?.table.isListingCurrent == true
        case .openInNewWindow:
            fileTable.isFocused && window?.attachedSheet == nil && fileTable.selectedFolder != nil
        case .quickLook:
            fileTable.isFocused && window?.attachedSheet == nil && fileTable.isListingCurrent
                && fileTable.selectedItems.count == 1
        case .newTab, .closeTab, .newWindow, .nextTab, .previousTab, .reopenClosed, .goToTab1, .goToTab2,
             .goToTab3, .goToTab4, .goToTab5, .goToTab6, .goToTab7, .goToTab8, .goToLastTab:
            window?.attachedSheet == nil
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

    // MARK: - Quick Look
    //
    // The app has one panel, which the windows take turns to control. Asking for it makes it, at a
    // cost in launch time and memory, so only Space may do that.

    /// The panel, if it has been made and is on screen with this window in control of it.
    private var ownPreviewPanel: QLPreviewPanel? {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(),
              panel.isVisible, panel.dataSource === self else { return nil }
        return panel
    }

    /// Opens the preview over the single selected item, or closes it if it is already open.
    private func toggleQuickLook() {
        if ownPreviewPanel != nil { return closeQuickLook() }
        guard let item = fileTable.selectedItems.first, let panel = QLPreviewPanel.shared() else { return }
        previewItem = QuickLookItem(item)
        // Ordering it front makes it ask who controls it; see `beginPreviewPanelControl`.
        panel.makeKeyAndOrderFront(nil)
        if panel.dataSource === self { panel.reloadData() }
    }

    private func closeQuickLook() {
        previewItem = nil
        ownPreviewPanel?.orderOut(nil)
    }

    /// Points an open preview at the active pane's selection, as after it changes, or a switch of
    /// tab or pane; closes it if that is not one item.
    private func syncQuickLook() {
        guard let panel = ownPreviewPanel else { return }
        guard pointPreviewAtSelection() else { return closeQuickLook() }
        panel.reloadData()
    }

    private func pointPreviewAtSelection() -> Bool {
        let selected = fileTable.selectedItems
        previewItem = selected.count == 1 ? QuickLookItem(selected[0]) : nil
        return previewItem != nil
    }

    // The panel asks the responder chain who controls it; the window controller is in that chain.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    // AppKit does not mark these two as the main thread's, though it calls them on it.
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        let panel = panel!
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
            // Taken over from another window, or just opened.
            if pointPreviewAtSelection() {
                panel.reloadData()
            } else {
                // Not from inside the hand-over.
                Task { [weak self] in self?.syncQuickLook() }
            }
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        let panel = panel!
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
            previewItem = nil
        }
    }

    // MARK: QLPreviewPanelDataSource

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewItem == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        index == 0 ? previewItem : nil
    }

    // MARK: QLPreviewPanelDelegate

    /// Takes over the panel so its keys reach the window's command handling, and so the arrows and
    /// Space keep working while it is open. Only key-downs: the key-up of the Space that opened
    /// the panel also arrives here, and must not close it again at once.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        // Arrow keys carry the numeric-pad and fn bits on real hardware too, so only the
        // modifiers that change what a key means block the hand-off.
        let blocked = event.modifierFlags.intersection([.control, .option, .command])
        switch event.keyCode {
        case 125, 126:  // up and down arrows move the selection, which moves the preview
            if blocked.isEmpty { fileTable.forwardSelectionKey(event); return true }
        case 49:  // space toggles the preview closed
            if blocked.isEmpty { closeQuickLook(); return true }
        default:
            break
        }
        return false
    }

    // MARK: - Clipboard and context menus

    private func setUpClipboardAndMenus() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshClipboard), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        let drop: (FileDrop.Plan) -> Void = { [weak self] plan in
            self?.withTarget { self?.operations.drop(plan, $0) }
        }
        sidebar.onDrop = drop
        addressBar.onDrop = drop
        addressBar.onOpenTerminal = { [weak self] in self?.openTerminal($0) }
        addressBar.onCopyPath = { [weak self] in self?.copyPaths([$0], quoted: true) }
        NSApp.registerServicesMenuSendTypes([.fileURL], returnTypes: [])
        loadRootName()
    }

    @objc private func refreshClipboard() {
        operations.clipboard.refresh()
    }

    private var contextMenuBuilder: ContextMenuBuilder {
        ContextMenuBuilder(
            run: { [weak self] in self?.run($0) },
            openInTabs: { [weak self] in $0.forEach { self?.openTab($0) } },
            openInWindows: { [weak self] in $0.forEach { self?.manager.newWindow(at: $0) } },
            isAvailable: { [weak self] command in
                guard let self else { return false }
                // These take something away, so only what the user selected will do.
                let removes: [Command] = [.moveToTrash, .deletePermanently, .mergeInto, .cut, .moveToOtherPane]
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

    @objc func menuNewTab(_ sender: Any?) { run(.newTab) }
    @objc func menuCloseTab(_ sender: Any?) { run(.closeTab) }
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
    @objc func menuCopyToOtherPane(_ sender: Any?) { run(.copyToOtherPane) }
    @objc func menuMoveToOtherPane(_ sender: Any?) { run(.moveToOtherPane) }
    @objc func splitVertically(_ sender: Any?) { split(.vertical) }
    @objc func splitHorizontally(_ sender: Any?) { split(.horizontal) }
    @objc func unsplit(_ sender: Any?) { closeOtherPane() }

    private static let menuCommands: [Selector: Command] = [
        #selector(menuNewFolder): .newFolder, #selector(menuNewFromTemplate): .newTextDocument,
        #selector(menuDuplicate): .duplicate, #selector(menuRename): .rename,
        #selector(menuMoveToTrash): .moveToTrash, #selector(menuDeletePermanently): .deletePermanently,
        #selector(menuCompressZip): .compress, #selector(menuCompress7z): .compress,
        #selector(menuExtract): .extract, #selector(menuMergeInto): .mergeInto,
        #selector(menuNewTextDocument): .newTextDocument, #selector(menuPasteMove): .pasteMove,
        #selector(menuInvertSelection): .invertSelection, #selector(menuOpenTerminal): .openTerminal,
        #selector(menuCopyToOtherPane): .copyToOtherPane, #selector(menuMoveToOtherPane): .moveToOtherPane,
    ]

    // MARK: - View menu

    @objc func toggleAllSizes(_ sender: Any?) {
        fileTable.toggleSizes()
        shareViewOptions()
    }
    @objc func toggleProjectBadges(_ sender: Any?) {
        fileTable.toggleBadges()
        shareViewOptions()
    }
    @objc func toggleItemCheckBoxes(_ sender: Any?) {
        fileTable.toggleCheckBoxes()
        shareViewOptions()
    }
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
        case #selector(splitVertically): menuItem.state = shown.orientation == .vertical ? .on : .off
        case #selector(splitHorizontally): menuItem.state = shown.orientation == .horizontal ? .on : .off
        case #selector(unsplit): return shown.isSplit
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
                let removes = [.moveToTrash, .deletePermanently, .mergeInto, .moveToOtherPane].contains(command)
                return isAvailable(command) && !(needsSelection && fileTable.selectedItems.isEmpty)
                    && !(removes && !fileTable.isSelectionUsers)
            }
        }
        return true
    }

    func windowDidMove(_ notification: Notification) { manager.scheduleSave() }

    func windowDidEndLiveResize(_ notification: Notification) { manager.scheduleSave() }

    func windowDidBecomeKey(_ notification: Notification) {
        manager.scheduleSave()
        statusBar.setRefreshesPeriodically(true)
    }

    func windowDidResignKey(_ notification: Notification) {
        statusBar.setRefreshesPeriodically(false)
    }

    func windowWillClose(_ notification: Notification) {
        // Recorded while the tabs can still say where they are.
        manager.windowWillClose(self)
        closeQuickLook()
        for pane in contents.values.flatMap(\.panes) {
            pane.table.stopReading()
            pane.state.suspend()
        }
        NotificationCenter.default.removeObserver(self, name: NSApplication.didBecomeActiveNotification, object: nil)
        statusBar.setRefreshesPeriodically(false)
        sizer.cancel()
        sidebar.stopWatching()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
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
        showStrip()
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
