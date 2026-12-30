import AppKit
import ExplorerCore

/// Says when the user has made a selection gesture, even one that leaves the selection as it
/// was, for which there is no selection-changed notification.
private final class GestureTableView: NSTableView {
    var onSelectionGesture: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let pressed = row(at: convert(event.locationInWindow, from: nil))
        super.mouseDown(with: event)
        // The second click of a double-click opens; the first has been reported.
        if pressed >= 0, event.clickCount == 1 { onSelectionGesture?() }
    }

    override func keyDown(with event: NSEvent) {
        super.keyDown(with: event)
        if Self.selects(event) { onSelectionGesture?() }
    }

    override func selectAll(_ sender: Any?) {
        super.selectAll(sender)
        onSelectionGesture?()
    }

    /// The up and down arrows, typing, which selects by name, and Command-A, which comes here
    /// when the Edit menu has not taken it.
    private static func selects(_ event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "a" {
            return true
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        if let key = event.specialKey { return key == .upArrow || key == .downArrow }
        guard let first = event.characters?.unicodeScalars.first else { return false }
        return !CharacterSet.controlCharacters.contains(first)
    }
}

/// The current folder as a sortable list, or the reason it cannot be listed.
final class FileTableViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSMenuDelegate {
    private let state: BrowserState
    private let table = GestureTableView()
    private let scroll = NSScrollView()
    private let message = NSTextField(labelWithString: "")
    private let icons = IconCache()
    /// False in UI tests, which neither read nor write the user's columns.
    private let persists: Bool
    /// What is saved, so as to write only changes.
    private var savedLayout: ColumnLayout?
    /// True while something else, such as the address field, must not lose focus to a new listing.
    var holdsFocusElsewhere: () -> Bool = { false }
    /// Asks whether to open that many items, and calls `proceed` if so.
    var confirmOpen: (_ count: Int, _ proceed: @escaping () -> Void) -> Void = { _, proceed in proceed() }
    /// Told the selected items whenever they, or what is known about them, may have changed.
    var onSelectionChange: (([FileItem]) -> Void)?
    /// Told when the list has been scrolled.
    var onScroll: (() -> Void)?
    /// What was selected and scrolled to before a relaunch, until the folder has been listed.
    private var restoring: (folder: String, selection: [String], scroll: WindowState.Scroll?)?
    /// True if the user made the selection, rather than a navigation or a reload.
    private(set) var isSelectionUsers = false
    /// True from a refresh until its listing is shown, which keeps a user's selection theirs.
    private var isRefreshing = false
    /// True while `update` is changing the rows, during which the selection is in between.
    private var isUpdating = false
    /// More than this at once is confirmed first.
    private static let unconfirmedOpenLimit = 15

    /// What the table shows; `state` may be ahead of it until `update()`.
    private var items: [FileItem] = []
    private var folder: URL?
    private var revision: Int?

    init(state: BrowserState, persists: Bool) {
        self.state = state
        self.persists = persists
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        view = NSView()
        makeTable()

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(tableSpaceChanged),
            name: NSView.frameDidChangeNotification, object: scroll.contentView
        )
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(tableScrolled),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView
        )

        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.isHidden = true
        message.setAccessibilityIdentifier("listingMessage")

        for subview in [scroll, message] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            message.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private static func title(of key: SortKey) -> String {
        switch key {
        case .name: "Name"
        case .dateModified: "Date Modified"
        case .dateCreated: "Date Created"
        case .dateAdded: "Date Added"
        case .kind: "Kind"
        case .size: "Size"
        case .fileExtension: "Extension"
        }
    }

    private func addColumns(_ layout: ColumnLayout) {
        for key in layout.order.compactMap(SortKey.init) {
            let id = key.rawValue
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = Self.title(of: key)
            // The name takes up what the others leave, which must not squeeze it out of sight.
            column.minWidth = key == .name ? 200 : ColumnLayout.minimumWidth
            column.width = layout.widths[id] ?? ColumnLayout.minimumWidth
            // Only the name stretches and shrinks with the window, wherever it has been moved.
            column.resizingMask = key == .name ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            column.isHidden = layout.hidden.contains(id)
            column.headerCell.alignment = key == .size ? .right : .left
            column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            table.addTableColumn(column)
        }
    }

    private func makeTable() {
        let layout = persists ? ColumnLayout.saved() : .default
        addColumns(layout)
        savedLayout = layout
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        table.headerView?.menu = menu
        table.style = .inset
        table.rowSizeStyle = .custom
        // Finder's list view pitches rows 20 pt apart.
        table.rowHeight = 20
        table.intercellSpacing.height = 0
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsTypeSelect = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.sortDescriptors = [NSSortDescriptor(key: state.sort.key.rawValue, ascending: state.sort.ascending)]
        table.setAccessibilityIdentifier("fileTable")
        // Folders can be dragged to the sidebar, not yet out of the app.
        table.setDraggingSourceOperationMask(.link, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.dataSource = self
        table.delegate = self
        table.onSelectionGesture = { [weak self] in
            self?.restoring = nil
            self?.isSelectionUsers = true
            self?.reportSelection()
        }
        table.target = self
        table.doubleAction = #selector(openClickedRow)
    }

    // MARK: - Columns

    /// The table is left as wide as the space for it, cutting off columns that do not fit with
    /// nothing to scroll; tiling makes it as wide as its columns.
    @objc private func tableSpaceChanged() {
        table.tile()
    }

    @objc private func tableScrolled() {
        onScroll?()
    }

    private var columnLayout: ColumnLayout {
        let columns = table.tableColumns
        return ColumnLayout(
            order: columns.map(\.identifier.rawValue),
            widths: Dictionary(uniqueKeysWithValues: columns.map { ($0.identifier.rawValue, Double($0.width)) }),
            hidden: Set(columns.filter(\.isHidden).map(\.identifier.rawValue))
        )
    }

    private func saveColumns() {
        guard persists else { return }
        let layout = columnLayout
        guard layout != savedLayout else { return }
        savedLayout = layout
        layout.save()
    }

    func tableViewColumnDidMove(_ notification: Notification) {
        saveColumns()
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        saveColumns()
    }

    /// The header's menu: the columns to show, and whether folders stay on top.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for key in ColumnLayout.default.order.compactMap(SortKey.init) {
            let id = NSUserInterfaceItemIdentifier(key.rawValue)
            guard let column = table.tableColumn(withIdentifier: id) else { continue }
            let item = menu.addItem(
                withTitle: Self.title(of: key), action: #selector(toggleColumn), keyEquivalent: ""
            )
            item.target = self
            item.representedObject = column
            item.state = column.isHidden ? .off : .on
            item.isEnabled = key != .name
        }
        menu.addItem(.separator())
        let folders = menu.addItem(
            withTitle: "Keep Folders on Top", action: #selector(toggleFoldersFirst), keyEquivalent: ""
        )
        folders.target = self
        folders.state = state.sort.foldersFirst ? .on : .off
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? NSTableColumn else { return }
        column.isHidden.toggle()
        // Cells are only made for shown columns.
        table.reloadData(
            forRowIndexes: IndexSet(items.indices), columnIndexes: IndexSet(table.tableColumns.indices)
        )
        saveColumns()
    }

    @objc private func toggleFoldersFirst() {
        state.sort.foldersFirst.toggle()
    }

    /// Brings the table in line with `state`, keeping selection and scroll within a folder.
    func update() {
        guard let listed = state.listedFolder else { return }
        // `state` also reports changes that leave the listing alone, such as leaving a folder.
        guard listed != folder || state.revision != revision else { return }
        revision = state.revision
        isUpdating = true
        defer {
            isRefreshing = false
            isUpdating = false
            reportSelection()
        }
        let isNewFolder = listed != folder
        let selected = Set(table.selectedRowIndexes.map { items[$0].url })
        let oldURLs = items.map(\.url)
        items = state.items
        folder = listed

        if !isNewFolder, oldURLs == items.map(\.url) {
            // Same rows in the same order, as when the metadata arrives: redraw in place.
            table.reloadData(
                forRowIndexes: IndexSet(items.indices),
                columnIndexes: IndexSet(table.tableColumns.indices)
            )
        } else if isNewFolder {
            isSelectionUsers = false
            table.reloadData()
            selectDefaultRow()
        } else {
            let origin = scroll.contentView.bounds.origin
            table.reloadData()
            let rows = items.indices.filter { selected.contains(items[$0].url) }
            table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
            isSelectionUsers = SelectionOrigin.staysUsers(
                isSelectionUsers, selected: selected, restored: Set(rows.map { items[$0].url }),
                isRefresh: isRefreshing
            )
            // The list may have become shorter than where we were.
            table.tile()
            let clip = scroll.contentView
            let wanted = NSRect(origin: origin, size: clip.bounds.size)
            clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        restorePlace(rowsMoved: isNewFolder || oldURLs != items.map(\.url))
        showError(state.listingError)
        moveFocus(isNewFolder: isNewFolder)
    }

    // MARK: - Where we were

    /// Selects and scrolls to these once `folder` is listed. Nil forgets what was asked before.
    func restore(_ place: WindowState?) {
        restoring = place.map { ($0.path, $0.selection, $0.scroll) }
    }

    /// The selected paths and the scroll position in the current folder.
    var place: (selection: [String], scroll: WindowState.Scroll?) {
        let current = state.history.current
        if let restoring, restoring.folder == current.lexicalPath { return (restoring.selection, restoring.scroll) }
        // While the next folder loads, the rows still belong to the previous one.
        guard folder == current else { return ([], nil) }
        let selected = WindowState.selectionToStore(table.selectedRowIndexes.filteredIndexSet(
            includeInteger: items.indices.contains
        )) { items[$0].url.path }
        return (selected, scrollPosition)
    }

    /// Where the visible rows start, below the header.
    private var visibleTop: CGFloat {
        scroll.contentView.bounds.minY + scroll.contentView.contentInsets.top
    }

    private var scrollPosition: WindowState.Scroll? {
        guard !items.isEmpty else { return nil }
        let top = visibleTop
        var row = table.row(at: NSPoint(x: table.bounds.midX, y: top))
        if row < 0 { row = top < table.rect(ofRow: 0).minY ? 0 : items.count - 1 }
        return WindowState.Scroll(path: items[row].url.path, offset: top - table.rect(ofRow: row).minY)
    }

    /// Applied to each pass of the first listing that moves the rows. The selection is not the
    /// user's, so no folders are added up.
    private func restorePlace(rowsMoved: Bool) {
        guard let restoring else { return }
        guard folder?.lexicalPath == restoring.folder, state.listingError == nil else {
            self.restoring = nil
            return
        }
        if state.isDetailed { self.restoring = nil }
        guard rowsMoved else { return }
        let wanted = Set(restoring.selection)
        let rows = IndexSet(items.indices.filter { wanted.contains(items[$0].url.path) })
        // With all of it gone, the default row stays selected.
        if !rows.isEmpty || wanted.isEmpty { table.selectRowIndexes(rows, byExtendingSelection: false) }
        isSelectionUsers = false
        table.tile()
        if let position = restoring.scroll,
           let row = items.firstIndex(where: { $0.url.path == position.path }) {
            let clip = scroll.contentView
            var bounds = clip.bounds
            bounds.origin.y = table.rect(ofRow: row).minY + position.offset - clip.contentInsets.top
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            scroll.reflectScrolledClipView(clip)
        } else if let first = rows.first {
            table.scrollRowToVisible(first)
        }
    }

    private func reportSelection() {
        onSelectionChange?(table.selectedRowIndexes.filter(items.indices.contains).map { items[$0] })
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating else { return }
        isSelectionUsers = true
        reportSelection()
    }

    /// Focus goes to a newly listed table, and never stays on a hidden one.
    private func moveFocus(isNewFolder: Bool) {
        guard let window = view.window, !holdsFocusElsewhere() else { return }
        if state.listingError != nil {
            if isNewFolder || window.firstResponder === table { window.makeFirstResponder(nil) }
        } else if isNewFolder || window.firstResponder === window {
            window.makeFirstResponder(table)
        }
    }

    /// The hinted item if it is here, else the first row.
    private func selectDefaultRow() {
        guard !items.isEmpty else { return }
        select(row: state.selectionHint.flatMap(row(of:)) ?? 0)
    }

    /// The user has asked for the folder to be read again.
    func willRefresh() {
        isRefreshing = true
    }

    /// Selects the file at `url`, if it is listed.
    func select(_ url: URL) {
        if let row = row(of: url) { select(row: row) }
    }

    private func select(row: Int) {
        let wasUpdating = isUpdating
        isUpdating = true
        table.selectRowIndexes([row], byExtendingSelection: false)
        isUpdating = wasUpdating
        isSelectionUsers = false
        if !isUpdating { reportSelection() }
        table.scrollRowToVisible(row)
    }

    private func row(of url: URL) -> Int? {
        // /tmp, /var and /etc are links into "/private", which either side may or may not spell out.
        let path = url.lexicalPath
        let alias = path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : "/private" + path
        let paths = [url.path, path, alias]
        return items.firstIndex { paths.contains($0.url.path) }
    }

    private func showError(_ error: ListingError?) {
        message.stringValue = switch error {
        case nil: ""
        case .accessDenied: "You don't have permission to view this folder."
        case .notFound: "This folder no longer exists."
        case .notADirectory, .other, .cancelled: "This folder can't be opened."
        }
        message.isHidden = error == nil
        scroll.isHidden = error != nil
    }

    var isFocused: Bool { view.window?.firstResponder === table }

    /// Gives the table focus, or nothing if it is hidden behind an error.
    func focus() {
        view.window?.makeFirstResponder(state.listingError == nil ? table : nil)
    }

    /// Opens every selected file, then enters the first selected folder.
    func openSelection() {
        // While the next folder loads, the rows still belong to the previous one.
        guard folder == state.history.current else { return }
        let selected = table.selectedRowIndexes.map { items[$0] }
        let files = selected.filter { !$0.isDirectory }
        let toOpen = files + selected.filter(\.isDirectory).prefix(1)
        let open = { [state] in toOpen.forEach(state.open) }
        if toOpen.count > Self.unconfirmedOpenLimit {
            confirmOpen(toOpen.count, open)
        } else {
            open()
        }
    }

    @objc private func openClickedRow() {
        // -1 for a double-click on the header or below the rows.
        guard folder == state.history.current, items.indices.contains(table.clickedRow) else { return }
        state.open(items[table.clickedRow])
    }

    // MARK: - Data source and delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard items[row].isDirectory else { return nil }
        // Spelled as a folder, which a symlink to one is not; the sidebar goes by that.
        return URL(filePath: items[row].url.path, directoryHint: .isDirectory) as NSURL
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let chosen = tableView.sortDescriptors.first, let key = chosen.key.flatMap(SortKey.init) else { return }
        state.sort = FileSortDescriptor(key: key, ascending: chosen.ascending, foldersFirst: state.sort.foldersFirst)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let identifier = tableColumn?.identifier, let key = SortKey(rawValue: identifier.rawValue) else {
            return nil
        }
        let item = items[row]
        let reused = tableView.makeView(withIdentifier: identifier, owner: nil)
        if key == .name {
            let cell = reused as? NameCellView ?? NameCellView(identifier: identifier)
            cell.configure(item, icons: icons)
            return cell
        }
        let cell = reused as? TextCellView ?? TextCellView(identifier: identifier)
        cell.textField?.alignment = key == .size ? .right : .left
        let text = switch key {
        case .dateModified: Formatters.date(item.dateModified)
        case .dateCreated: Formatters.date(item.dateCreated)
        case .dateAdded: Formatters.date(item.dateAdded)
        case .fileExtension: item.fileExtension
        case .kind: item.kind
        case .size: Formatters.size(item)
        case .name: item.name
        }
        cell.configure(text, dimmed: item.isHidden)
        return cell
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        tableColumn?.identifier.rawValue == SortKey.name.rawValue ? items[row].name : nil
    }
}
