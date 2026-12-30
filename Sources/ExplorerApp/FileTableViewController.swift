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

    /// The up and down arrows, and typing, which selects by name.
    private static func selects(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        if let key = event.specialKey { return key == .upArrow || key == .downArrow }
        guard let first = event.characters?.unicodeScalars.first else { return false }
        return !CharacterSet.controlCharacters.contains(first)
    }
}

/// The current folder as a sortable list, or the reason it cannot be listed.
final class FileTableViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let state: BrowserState
    private let table = GestureTableView()
    private let scroll = NSScrollView()
    private let message = NSTextField(labelWithString: "")
    private let icons = IconCache()
    /// True while something else, such as the address field, must not lose focus to a new listing.
    var holdsFocusElsewhere: () -> Bool = { false }
    /// Asks whether to open that many items, and calls `proceed` if so.
    var confirmOpen: (_ count: Int, _ proceed: @escaping () -> Void) -> Void = { _, proceed in proceed() }
    /// Told the selected items whenever they, or what is known about them, may have changed.
    var onSelectionChange: (([FileItem]) -> Void)?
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

    init(state: BrowserState) {
        self.state = state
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

    private func makeTable() {
        let columns: [(SortKey, String, CGFloat, NSTextAlignment)] = [
            (.name, "Name", 420, .left),
            (.dateModified, "Date Modified", 190, .left),
            (.kind, "Kind", 160, .left),
            (.size, "Size", 90, .right),
        ]
        for (key, title, width, alignment) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key.rawValue))
            column.title = title
            column.width = width
            column.minWidth = 60
            column.headerCell.alignment = alignment
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: true)
            table.addTableColumn(column)
        }
        table.style = .inset
        table.rowSizeStyle = .custom
        // Finder's list view pitches rows 20 pt apart.
        table.rowHeight = 20
        table.intercellSpacing.height = 0
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsTypeSelect = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.sortDescriptors = [NSSortDescriptor(key: state.sort.key.rawValue, ascending: state.sort.ascending)]
        table.setAccessibilityIdentifier("fileTable")
        // Folders can be dragged to the sidebar, not yet out of the app.
        table.setDraggingSourceOperationMask(.link, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.dataSource = self
        table.delegate = self
        table.onSelectionGesture = { [weak self] in
            self?.isSelectionUsers = true
            self?.reportSelection()
        }
        table.target = self
        table.doubleAction = #selector(openClickedRow)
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

        showError(state.listingError)
        moveFocus(isNewFolder: isNewFolder)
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
        cell.textField?.textColor = .secondaryLabelColor
        cell.textField?.alignment = key == .size ? .right : .left
        cell.textField?.stringValue = switch key {
        case .dateModified: Formatters.dateModified(item)
        case .kind: item.kind
        case .size: Formatters.size(item)
        case .name: item.name
        // No columns show these yet.
        case .dateCreated, .dateAdded, .fileExtension: ""
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        tableColumn?.identifier.rawValue == SortKey.name.rawValue ? items[row].name : nil
    }
}
