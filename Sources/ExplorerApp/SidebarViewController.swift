import AppKit
import ExplorerCore
import os

/// One outline row: a section header, or an item of that section. A folder can be in two
/// sections, so a row is told apart by both.
private final class SidebarNode: NSObject {
    let section: String
    let item: SidebarItem?
    let children: [SidebarNode]

    init(section: SidebarSection) {
        self.section = section.title
        item = nil
        children = section.items.map { SidebarNode(section: section.title, item: $0) }
    }

    private init(section: String, item: SidebarItem) {
        self.section = section
        self.item = item
        children = []
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? SidebarNode else { return false }
        return section == other.section && item?.url == other.item?.url
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(section)
        hasher.combine(item?.url)
        return hasher.finalize()
    }
}

/// Says when a drag leaves it.
private final class DropOutlineView: NSOutlineView {
    var onDragLeft: () -> Void = {}

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDragLeft()
        super.draggingExited(sender)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDragLeft()
        super.draggingEnded(sender)
    }
}

/// The source list of favorites, iCloud Drive and volumes.
@MainActor final class SidebarViewController: NSViewController {
    var onSelect: ((URL) -> Void)?
    /// A row has been clicked, which takes the focus on to the content.
    var onClick: (() -> Void)?

    private static let favorites = "Favorites"
    private static let pinnedKey = "pinnedFolders"
    /// Carries the URL of a pinned row that is being dragged to another place.
    private static let pinnedType = NSPasteboard.PasteboardType("explorer.sidebar.pinned")
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Explorer", category: "sidebar")

    private let outline = DropOutlineView()
    /// Files have been dropped on one of the folders.
    var onDrop: (FileDrop.Plan) -> Void = { _ in }
    private let spring = SpringLoader()
    private let volumes = VolumeMonitor()
    /// Follows the folders that pins are in.
    private let pinWatcher = FolderSetWatcher()
    /// What `sections` was made from.
    private var shown: [SidebarSection] = []
    /// False in UI tests, which neither read nor write the user's pins.
    private let persists: Bool
    private var model = SidebarModel()
    /// The saved bookmark of each pin, by path; a save must not lose that of a missing folder.
    private var bookmarks: [String: Data] = [:]
    /// Volumes being ejected, by path.
    private var ejecting: Set<String> = []
    /// The folder last chosen with the keyboard, by path, until something else navigates.
    private var keyboardTarget: String?
    /// Until the saved pins are read, a change would overwrite them.
    private var isLoaded = false
    private var sections: [SidebarNode] = []
    private var collapsed: Set<String> = []
    private var current: URL?
    /// Bumped by every reload, so a slow one cannot overwrite a newer one.
    private var generation = 0
    /// The latest save; each waits for the one before, so the last change wins.
    private var saving: Task<Void, Never>?
    /// True while the selection is being set from here, which must not navigate.
    private var isUpdating = false

    init(persists: Bool) {
        self.persists = persists
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        let background = NSVisualEffectView()
        background.material = .sidebar
        view = background

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        // Follows the sidebar icon size chosen in System Settings, as Finder does.
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.setAccessibilityIdentifier("sidebar")
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(rowClicked)
        outline.onDragLeft = { [spring] in spring.cancel() }
        outline.registerForDraggedTypes([.fileURL, Self.pinnedType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.setDraggingSourceOperationMask([], forLocal: false)
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        volumes.onChange = { [weak self] in self?.volumesChanged(unmounted: $0) }
        pinWatcher.onChange = { [weak self] in self?.reload() }
        // Another window has changed the pins, which this one must not overwrite with old ones.
        NotificationCenter.default.addObserver(
            self, selector: #selector(pinsChangedElsewhere), name: Self.pinsChanged, object: nil
        )
        loadPins()
    }

    private var hasFocus: Bool { view.window?.firstResponder === outline }

    /// True while the arrow keys are going through the sidebar, which a new listing must not stop.
    var keepsFocus: Bool { keyboardTarget != nil && hasFocus }

    /// Reads the sections again, off the main thread.
    func reload() {
        generation += 1
        let generation = generation
        let model = model
        Task {
            let (loaded, folders) = await Self.sections(of: model)
            guard generation == self.generation else { return }
            show(loaded)
            // What changed before the watching began has to be read again.
            if await pinWatcher.watch(folders), generation == self.generation { reload() }
        }
    }

    func stopWatching() {
        generation += 1
        pinWatcher.stop()
    }

    /// Selects the row for `folder`, if there is one.
    func highlight(_ folder: URL) {
        current = folder
        // Back, Up and the like lead elsewhere, and the focus goes on to the content again.
        if folder.lexicalPath != keyboardTarget { keyboardTarget = nil }
        selectCurrent()
    }

    // MARK: - Contents

    private static let pinsChanged = Notification.Name("explorer.pinsChanged")

    @objc private func pinsChangedElsewhere(_ notification: Notification) {
        if notification.object as AnyObject !== self { loadPins() }
    }

    private func loadPins() {
        let data = persists ? UserDefaults.standard.data(forKey: Self.pinnedKey) : nil
        guard let data else {
            isLoaded = true
            return reload()
        }
        Task {
            let saved = await Self.decode(data)
            model = SidebarModel(pinned: saved.urls)
            bookmarks = saved.bookmarks
            isLoaded = true
            if saved.needsResave { save() }
            reload()
        }
    }

    private func save() {
        guard persists else { return }
        let urls = model.pinned
        saving = Task { [previous = saving] in
            await previous?.value
            // Read only now: the save before may have made new ones.
            let saved = await Self.encode(urls, bookmarks: bookmarks)
            bookmarks = saved.bookmarks
            UserDefaults.standard.set(saved.data, forKey: Self.pinnedKey)
            NotificationCenter.default.post(name: Self.pinsChanged, object: self)
        }
    }

    @concurrent private static func sections(
        of model: SidebarModel
    ) async -> (sections: [SidebarSection], foldersToWatch: [URL]) {
        (model.sections(), model.foldersToWatch())
    }

    @concurrent private static func decode(
        _ data: Data
    ) async -> (urls: [URL], bookmarks: [String: Data], needsResave: Bool) {
        SidebarModel.decodePinned(data)
    }

    @concurrent private static func encode(
        _ urls: [URL], bookmarks: [String: Data]
    ) async -> (data: Data, bookmarks: [String: Data]) {
        SidebarModel.encodePinned(urls, bookmarks: bookmarks)
    }

    private func show(_ loaded: [SidebarSection]) {
        // Most changes near a pin leave the sidebar as it was.
        guard loaded != shown else { return }
        shown = loaded
        isUpdating = true
        sections = loaded.map(SidebarNode.init(section:))
        outline.reloadData()
        for node in sections where !collapsed.contains(node.section) {
            outline.expandItem(node)
        }
        isUpdating = false
        selectCurrent()
    }

    private func selectCurrent() {
        guard let path = current?.lexicalPath else { return }
        // A folder in two sections keeps the row that was chosen.
        if node(at: outline.selectedRow)?.item?.url.lexicalPath == path { return }
        let row = (0..<outline.numberOfRows).first {
            guard let item = node(at: $0)?.item else { return false }
            return item.isAvailable && item.url.lexicalPath == path
        }
        isUpdating = true
        if let row {
            outline.selectRowIndexes([row], byExtendingSelection: false)
        } else {
            outline.deselectAll(nil)
        }
        isUpdating = false
    }

    private func node(at row: Int) -> SidebarNode? {
        row >= 0 ? outline.item(atRow: row) as? SidebarNode : nil
    }

    @objc private func rowClicked() {
        // No row: a press that selected one has ended somewhere else.
        guard outline.clickedRow >= 0 else { return selectCurrent() }
        guard let item = node(at: outline.clickedRow)?.item, item.isAvailable else { return }
        keyboardTarget = nil
        onSelect?(item.url)
        onClick?()
    }

    // MARK: - Volumes

    private func volumesChanged(unmounted: URL?) {
        if let volume = unmounted?.lexicalPath, let path = current?.lexicalPath,
           path == volume || path.hasPrefix(volume + "/") {
            onSelect?(FileManager.default.homeDirectoryForCurrentUser)
        }
        reload()
    }

    /// The row goes when the system says the volume has.
    private func eject(_ item: SidebarItem) {
        // A second click would fail, on a volume that the first is taking away.
        let path = item.url.lexicalPath
        guard ejecting.insert(path).inserted else { return }
        Task {
            defer { ejecting.remove(path) }
            do {
                try await Self.unmount(item.url)
            } catch {
                Self.log.error("could not eject: \(error.localizedDescription, privacy: .public)")
                showEjectFailure(of: item.title, error)
            }
        }
    }

    @concurrent private static func unmount(_ volume: URL) async throws {
        try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
    }

    private func showEjectFailure(of name: String, _ error: any Error) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "The disk “\(name)” couldn't be ejected."
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }

    // MARK: - Pinning

    func addToFavorites(_ folders: [URL]) {
        // Before the saved pins are read, a change would overwrite them.
        if isLoaded { pin(folders, before: nil) }
    }

    private func pin(_ urls: [URL], before: URL?) {
        Task {
            let folders = await Self.folders(in: urls)
            guard !folders.isEmpty else { return }
            for url in folders {
                model.pin(url)
                model.movePinned(url, before: before)
            }
            save()
            reload()
        }
    }

    /// Those that are folders, and not packages.
    @concurrent private static func folders(in urls: [URL]) async -> [URL] {
        urls.filter {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            return values?.isDirectory == true && values?.isPackage != true
        }
    }

    @objc private func removeFromSidebar(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        model.unpin(url)
        save()
        reload()
    }

    private func draggedFolders(_ info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]
        // By spelling alone: the disk is not read while dragging.
        return urls?.filter(\.hasDirectoryPath) ?? []
    }

    /// The folder of the row a file drag is on, rather than between rows.
    private func dropFolder(_ info: any NSDraggingInfo, item: Any?, index: Int) -> URL? {
        guard draggedPin(info) == nil, index == NSOutlineViewDropOnItemIndex,
              let entry = (item as? SidebarNode)?.item, entry.isAvailable else { return nil }
        return entry.url
    }

    private func draggedPin(_ info: any NSDraggingInfo) -> URL? {
        info.draggingPasteboard.string(forType: Self.pinnedType).flatMap(URL.init(string:))
    }
}

// MARK: - Data source and delegate

extension SidebarViewController: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? SidebarNode)?.children.count ?? sections.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? SidebarNode)?.children[index] ?? sections[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? SidebarNode)?.item == nil
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? SidebarNode)?.item == nil
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? SidebarNode)?.item?.isAvailable == true
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        guard let entry = node.item else {
            let header = outlineView.makeView(withIdentifier: SidebarHeaderView.identifier, owner: nil)
                as? SidebarHeaderView ?? SidebarHeaderView()
            header.textField?.stringValue = node.section
            return header
        }
        let cell = outlineView.makeView(withIdentifier: SidebarItemView.identifier, owner: nil)
            as? SidebarItemView ?? SidebarItemView()
        cell.configure(entry)
        cell.onEject = { [weak self] in self?.eject(entry) }
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
        guard let node = node(at: row) else { return }
        rowView.setAccessibilityTitle(node.item?.title ?? node.section)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        // A press may be the start of a drag; a click reports itself through the action.
        let event = NSApp.currentEvent?.type
        guard !isUpdating, event != .leftMouseDown, event != .leftMouseDragged,
              let url = node(at: outline.selectedRow)?.item?.url
        else { return }
        keyboardTarget = event == .keyDown ? url.lexicalPath : nil
        onSelect?(url)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if let node = notification.userInfo?["NSObject"] as? SidebarNode { collapsed.insert(node.section) }
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if let node = notification.userInfo?["NSObject"] as? SidebarNode { collapsed.remove(node.section) }
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let entry = (item as? SidebarNode)?.item, entry.kind == .pinned else { return nil }
        let writer = NSPasteboardItem()
        writer.setString(entry.url.absoluteString, forType: Self.pinnedType)
        return writer
    }

    func outlineView(
        _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
        endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
        // The press that started the drag selected the row without going there.
        selectCurrent()
    }

    /// Files dropped on a folder go into it. Folders dropped between rows, or on the Favorites
    /// header, are pinned there.
    func outlineView(
        _ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
        proposedItem item: Any?, proposedChildIndex index: Int
    ) -> NSDragOperation {
        let folder = dropFolder(info, item: item, index: index)
        spring.hover(folder, dragging: info) { [weak self] in self?.onSelect?($0) }
        if let folder { return FileDrop.plan(info, into: folder)?.drag ?? [] }
        guard isLoaded, let target = item as? SidebarNode, target.section == Self.favorites,
              let favorites = sections.first(where: { $0.section == Self.favorites })
        else { return [] }
        let isReorder = draggedPin(info) != nil
        guard isReorder || !draggedFolders(info).isEmpty else { return [] }

        let count = favorites.children.count
        let firstPinned = favorites.children.firstIndex { $0.item?.kind == .pinned } ?? count
        // Between rows means there; onto the header means at the end.
        let proposed = target.item != nil
            ? favorites.children.firstIndex(of: target) ?? count
            : index == NSOutlineViewDropOnItemIndex ? count : index
        outlineView.setDropItem(favorites, dropChildIndex: max(proposed, firstPinned))

        if isReorder { return .move }
        return info.draggingSourceOperationMask.contains(.link) ? .link : .copy
    }

    func outlineView(
        _ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int
    ) -> Bool {
        spring.cancel()
        if let folder = dropFolder(info, item: item, index: index) {
            guard let plan = FileDrop.plan(info, into: folder) else { return false }
            onDrop(plan)
            return true
        }
        guard let favorites = item as? SidebarNode, index >= 0 else { return false }
        let before = favorites.children.dropFirst(index).compactMap(\.item).first { $0.kind == .pinned }?.url
        if let moved = draggedPin(info) {
            model.movePinned(moved, before: before)
            save()
            reload()
            return true
        }
        let folders = draggedFolders(info)
        guard !folders.isEmpty else { return false }
        pin(folders, before: before)
        return true
    }
}

// MARK: - Context menu

extension SidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let entry = node(at: outline.clickedRow)?.item, entry.kind == .pinned else { return }
        let remove = menu.addItem(
            withTitle: "Remove from Sidebar", action: #selector(removeFromSidebar), keyEquivalent: ""
        )
        remove.target = self
        remove.representedObject = entry.url
    }
}
