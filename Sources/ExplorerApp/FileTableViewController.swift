import AppKit
import ExplorerCore

/// Says when the user has made a selection gesture, even one that leaves the selection as it
/// was, for which there is no selection-changed notification.
private final class GestureTableView: NSTableView, NSMenuItemValidation {
    var onSelectionGesture: (() -> Void)?
    /// The mouse button is down on the table, which must not change its rows meanwhile: the click
    /// would land on another one.
    private(set) var isTrackingClick = false
    var onClickTracked: (() -> Void)?
    /// The table has been given the keyboard.
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    /// A click on the name of the row that was already the only one selected, and no second click
    /// after it: Finder's way to start renaming.
    var onRenameClick: ((_ row: Int) -> Void)?
    /// Whether a point of the table is on the name shown in that row.
    var isOnName: (NSPoint, _ row: Int) -> Bool = { _, _ in false }
    var undoTitle: () -> String? = { nil }
    var redoTitle: () -> String? = { nil }
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    private var renameClick: Task<Void, Never>?
    /// The context menu for the row, or for the background with -1.
    var contextMenu: (_ row: Int) -> NSMenu? = { _ in nil }
    var canRun: (Command) -> Bool = { _ in false }
    var onCommand: (Command) -> Void = { _ in }
    /// The files a service would act on.
    var serviceURLs: () -> [URL] = { [] }
    var onEscape: () -> Void = {}
    /// The drag has gone elsewhere or ended.
    var onDragLeft: () -> Void = {}
    /// A middle click, or a ⌘-click (`needsName`); true if it opened a tab.
    var onOpenInTab: (_ point: NSPoint, _ needsName: Bool) -> Bool = { _, _ in false }

    override func otherMouseDown(with event: NSEvent) {
        cancelRenameClick()
        if event.buttonNumber != 2 || !onOpenInTab(convert(event.locationInWindow, from: nil), false) {
            super.otherMouseDown(with: event)
        }
    }

    /// A press has turned into a drag, during which the rows may change.
    func dragBegan() {
        cancelRenameClick()
        isTrackingClick = false
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDragLeft()
        super.draggingExited(sender)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDragLeft()
        super.draggingEnded(sender)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        cancelRenameClick()
        return contextMenu(row(at: convert(event.locationInWindow, from: nil)))
    }

    // MARK: - Clipboard, for the Edit menu

    @objc func copy(_ sender: Any?) { onCommand(.copy) }
    @objc func cut(_ sender: Any?) { onCommand(.cut) }
    @objc func paste(_ sender: Any?) { onCommand(.paste) }

    // MARK: - Services

    override func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        if returnType == nil, let sendType, Self.serviceTypes.contains(sendType), !serviceURLs().isEmpty {
            return self
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    static let serviceTypes: [NSPasteboard.PasteboardType] = [
        .fileURL, NSPasteboard.PasteboardType("NSFilenamesPboardType"),
    ]

    @objc(writeSelectionToPasteboard:types:)
    func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let urls = serviceURLs()
        guard !urls.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    func cancelRenameClick() {
        renameClick?.cancel()
        renameClick = nil
    }

    override func mouseDown(with event: NSEvent) {
        cancelRenameClick()
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.clickCount == 1, onOpenInTab(point, true) {
            return
        }
        let pressed = row(at: point)
        let wasSole = selectedRowIndexes == [pressed] && window?.firstResponder === self
            && window?.isKeyWindow == true
        isTrackingClick = true
        super.mouseDown(with: event)
        isTrackingClick = false
        // The second click of a double-click opens; the first has been reported.
        if pressed >= 0, event.clickCount == 1 { onSelectionGesture?() }
        // After the gesture, so that nothing waiting to be selected takes the click's place.
        onClickTracked?()
        guard wasSole, event.clickCount == 1, selectedRowIndexes == [pressed],
              event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]),
              isOnName(point, pressed), let window else { return }
        // A drag is not a click.
        let down = window.convertPoint(toScreen: event.locationInWindow)
        let up = NSEvent.mouseLocation
        guard hypot(up.x - down.x, up.y - down.y) < 4 else { return }
        renameClick = Task { [weak self] in
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            guard !Task.isCancelled, let self, selectedRowIndexes == [pressed],
                  self.window?.firstResponder === self else { return }
            onRenameClick?(pressed)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        cancelRenameClick()
        super.scrollWheel(with: event)
    }

    // MARK: - Undo

    /// In the chain only while the table has focus: a text field keeps its own text undo.
    @objc func undo(_ sender: Any?) { onUndo?() }
    @objc func redo(_ sender: Any?) { onRedo?() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)):
            let title = undoTitle()
            menuItem.title = title ?? "Undo"
            return title != nil
        case #selector(redo(_:)):
            let title = redoTitle()
            menuItem.title = title ?? "Redo"
            return title != nil
        case #selector(copy(_:)): return canRun(.copy)
        case #selector(cut(_:)): return canRun(.cut)
        case #selector(paste(_:)): return canRun(.paste)
        default:
            return true
        }
    }

    override func keyDown(with event: NSEvent) {
        cancelRenameClick()
        if event.keyCode == 53 { onEscape() }
        super.keyDown(with: event)
        if Self.selects(event) { onSelectionGesture?() }
    }

    override func selectAll(_ sender: Any?) {
        super.selectAll(sender)
        onSelectionGesture?()
    }

    /// The up and down arrows, and Command-A, which comes here when the Edit menu has not taken
    /// it. They say what is selected even when that stays as it was. Other keys, such as typing to
    /// select by name, only count if they change the selection, which is reported anyway: a key that
    /// does nothing must not make the row the app selected the user's, to be trashed by the next.
    private static func selects(_ event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "a" {
            return true
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        let key = event.specialKey
        return key == .upArrow || key == .downArrow
    }
}

/// A scroll area lists only what it scrolls and its scrollers to accessibility, which would leave
/// out the rename field beside the table.
private final class FileScrollView: NSScrollView {
    weak var editor: NSView?

    override func accessibilityChildren() -> [Any]? {
        let children = super.accessibilityChildren() ?? []
        guard let editor, editor.superview != nil else { return children }
        return children + NSAccessibility.unignoredChildren(from: [editor])
    }
}

/// The current folder as a sortable list, or the reason it cannot be listed.
final class FileTableViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSMenuDelegate {
    private let state: BrowserState
    private let table = GestureTableView()
    private let scroll = FileScrollView()
    private let message = NSTextField(labelWithString: "")
    private static let icons = IconCache()
    private var icons: IconCache { Self.icons }
    /// A folder asked to be opened in a new tab, or in a new window.
    var onOpenInTab: (URL) -> Void = { _ in }
    var onOpenInWindow: (URL) -> Void = { _ in }
    /// False in UI tests, which neither read nor write the user's columns.
    private let persists: Bool
    private let views: FolderViews
    /// True while a folder's view is being put on the table, which is no adjustment of it.
    private var isApplyingView = false
    private let details = RowDetails()
    /// Set when the details of the listing shown have changed.
    private var detailsChanged = false
    private(set) var showsBadges = true
    private(set) var showsCheckBoxes = false
    private static let checkColumn = NSUserInterfaceItemIdentifier("check")
    var calculatesSizes: Bool { details.calculatesSizes }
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

    private let renameEditor = RenameEditor()
    /// The name typed for the item at `url` is to be applied.
    var onRename: ((_ url: URL, _ typed: String) -> Void)?
    var onUndo: (() -> Void)? { didSet { table.onUndo = onUndo } }
    var onRedo: (() -> Void)? { didSet { table.onRedo = onRedo } }
    var undoTitle: () -> String? = { nil } { didSet { table.undoTitle = undoTitle } }
    var redoTitle: () -> String? = { nil } { didSet { table.redoTitle = redoTitle } }
    /// Changes whenever the user selects something or goes elsewhere, so that a selection meant
    /// for the outcome of an operation does not override theirs.
    private(set) var selectionTicket = 0
    /// What to select once it is listed.
    private var pending: (urls: [URL], rename: Bool)?
    /// What the table shows; `state` may be ahead of it until `update()`.
    private var items: [FileItem] = []
    private var folder: URL?
    private var revision: Int?
    var isCut: (URL) -> Bool = { _ in false }
    /// Files have been dropped here.
    var onDrop: (FileDrop.Plan) -> Void = { _ in }
    private let spring = SpringLoader()
    /// Builds the context menu: for the selected items, or for the background with none.
    var makeContextMenu: (_ items: [FileItem]) -> NSMenu? = { _ in nil }
    var onCommand: (Command) -> Void = { _ in } { didSet { table.onCommand = onCommand } }
    var canRun: (Command) -> Bool = { _ in false } { didSet { table.canRun = canRun } }
    var onEscape: () -> Void = {} { didSet { table.onEscape = onEscape } }
    var onFocus: () -> Void = {} { didSet { table.onFocus = onFocus } }
    /// Tells the panes of a split tab apart.
    var accessibilityName = "fileTable" { didSet { table.setAccessibilityIdentifier(accessibilityName) } }

    init(state: BrowserState, persists: Bool, views: FolderViews? = nil) {
        self.state = state
        self.persists = persists
        let views = views ?? FolderViews(persists: persists)
        self.views = views
        super.init(nibName: nil, bundle: nil)
        details.onChange = { [weak self] in
            self?.detailsChanged = true
            self?.update()
        }
        details.onBadge = { [weak self] in self?.redraw($0) }
        state.onSameListing = { [weak self] in
            guard let self else { return }
            details.read(items)
        }
        state.folderSort = { [views] in views.view(for: $0)?.sort }
        state.position = { [weak self] in self?.position }
        if persists {
            let defaults = UserDefaults.standard
            details.calculatesSizes = defaults.bool(forKey: "calculateAllSizes")
            showsBadges = defaults.object(forKey: "showProjectBadges") as? Bool ?? true
            showsCheckBoxes = defaults.bool(forKey: "itemCheckBoxes")
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        view = NSView()
        makeTable()
        if showsCheckBoxes { addCheckColumn() }
        views.load { [weak self] in self?.applyView() }

        scroll.documentView = table
        scroll.editor = renameEditor.field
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
        case .tags: "Tags"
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
        addColumns(views.defaultColumns)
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
        table.setAccessibilityIdentifier(accessibilityName)
        // Link is what pinning in the sidebar asks for.
        table.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: false)
        table.registerForDraggedTypes([.fileURL])
        table.onDragLeft = { [spring] in spring.cancel() }
        table.dataSource = self
        table.delegate = self
        table.onSelectionGesture = { [weak self] in
            self?.userSelected()
            self?.restoring = nil
            self?.isSelectionUsers = true
            self?.reportSelection()
        }
        table.onClickTracked = { [weak self] in self?.update() }
        table.contextMenu = { [weak self] in self?.contextMenu(row: $0) }
        table.serviceURLs = { [weak self] in self?.selectedItems.map(\.url) ?? [] }
        table.onRenameClick = { [weak self] row in
            guard let self, items.indices.contains(row) else { return }
            beginRename(items[row].url)
        }
        table.isOnName = { [weak self] point, row in self?.isOnName(point, row: row) ?? false }
        renameEditor.onCommit = { [weak self] url, typed in self?.onRename?(url, typed) }
        table.onOpenInTab = { [weak self] in self?.openInTab(at: $0, needsName: $1) ?? false }
        table.target = self
        table.doubleAction = #selector(openClickedRow)
    }

    // MARK: - Context menu, selection and cut

    private func contextMenu(row: Int) -> NSMenu? {
        guard isListingCurrent else { return nil }
        renameEditor.finish(commit: true)
        view.window?.makeFirstResponder(table)
        guard items.indices.contains(row) else { return makeContextMenu([]) }
        // A right-click chooses what it is on, keeping a selection it is part of.
        if !table.selectedRowIndexes.contains(row) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
        userSelected()
        restoring = nil
        isSelectionUsers = true
        reportSelection()
        return makeContextMenu(selectedItems)
    }

    /// Moves the selection as if the key had been pressed in the table: Quick Look forwards its
    /// arrows here while its panel is key.
    func forwardSelectionKey(_ event: NSEvent) {
        table.keyDown(with: event)
    }

    func invertSelection() {
        guard isListingCurrent else { return }
        restoring = nil
        table.selectRowIndexes(
            IndexSet(items.indices).subtracting(table.selectedRowIndexes), byExtendingSelection: false
        )
    }

    var hasItems: Bool { !items.isEmpty }

    /// What is cut has changed: the rows shown are drawn again.
    func redrawCut() {
        table.reloadData(
            forRowIndexes: IndexSet(items.indices), columnIndexes: IndexSet(table.tableColumns.indices)
        )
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
            .filter { $0.identifier != Self.checkColumn }
        return ColumnLayout(
            order: columns.map(\.identifier.rawValue),
            widths: Dictionary(uniqueKeysWithValues: columns.map { ($0.identifier.rawValue, Double($0.width)) }),
            hidden: Set(columns.filter(\.isHidden).map(\.identifier.rawValue))
        )
    }

    /// The user has changed the sort or the columns, which the folder keeps from now on.
    private func viewAdjusted() {
        guard !isApplyingView, let folder else { return }
        views.remember(state.sort, columnLayout, for: folder)
    }

    func tableViewColumnDidMove(_ notification: Notification) {
        viewAdjusted()
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        // Not when the name only follows the window.
        if (table.headerView?.resizedColumn ?? -1) >= 0 { viewAdjusted() }
    }

    func tableView(_ tableView: NSTableView, shouldReorderColumn column: Int, toColumn target: Int) -> Bool {
        guard showsCheckBoxes else { return true }
        return column != 0 && target != 0
    }

    // MARK: - Folder views

    /// Puts the view of the folder shown, or else the default one, on the table.
    private func applyView() {
        guard views.isReady, let folder else { return }
        let view = views.view(for: folder)
        let columns = view.map {
            ColumnLayout(order: $0.columns.order, widths: $0.columns.widths, hidden: $0.columns.hidden).repaired()
        } ?? views.defaultColumns
        apply(columns, sort: view?.sort ?? state.defaultSort)
    }

    private func apply(_ layout: ColumnLayout, sort: FileSortDescriptor) {
        isApplyingView = true
        defer { isApplyingView = false }
        state.sort = sort
        table.sortDescriptors = [NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)]
        var shown = columnLayout
        var wanted = layout
        // The name's width follows the window.
        shown.widths["name"] = nil
        wanted.widths["name"] = nil
        guard shown != wanted else { return }
        let first = showsCheckBoxes ? 1 : 0
        for (index, id) in layout.order.enumerated() {
            let from = table.column(withIdentifier: NSUserInterfaceItemIdentifier(id))
            guard from >= 0 else { continue }
            let column = table.tableColumns[from]
            column.isHidden = layout.hidden.contains(id)
            if id != SortKey.name.rawValue { column.width = layout.widths[id] ?? column.width }
            if from != index + first { table.moveColumn(from, toColumn: index + first) }
        }
        table.sizeToFit()
        redrawAll()
    }

    func applyViewToAll() {
        state.defaultSort = state.sort
        views.applyToAll(columnLayout)
    }

    func resetView() {
        guard let folder else { return }
        views.reset(folder)
        applyView()
    }

    func saveViews() {
        views.flush()
    }

    // MARK: - View options

    func toggleSizes() {
        details.calculatesSizes.toggle()
        if persists { UserDefaults.standard.set(details.calculatesSizes, forKey: "calculateAllSizes") }
        if details.calculatesSizes, state.isDetailed, isListingCurrent { details.read(state.items) }
        detailsChanged = true
        update()
    }

    /// The window is closing.
    func stopReading() {
        details.leave()
    }

    func forgetSizes() {
        details.forgetSizes()
    }

    func toggleBadges() {
        showsBadges.toggle()
        if persists { UserDefaults.standard.set(showsBadges, forKey: "showProjectBadges") }
        redrawAll()
    }

    func toggleCheckBoxes() {
        showsCheckBoxes.toggle()
        if persists { UserDefaults.standard.set(showsCheckBoxes, forKey: "itemCheckBoxes") }
        if showsCheckBoxes {
            addCheckColumn()
        } else if let column = table.tableColumn(withIdentifier: Self.checkColumn) {
            table.removeTableColumn(column)
        }
        table.sizeToFit()
        redrawAll()
    }

    private func addCheckColumn() {
        let column = NSTableColumn(identifier: Self.checkColumn)
        column.width = 20
        column.minWidth = 20
        column.maxWidth = 20
        column.resizingMask = []
        column.title = "\u{2610}"
        table.addTableColumn(column)
        table.moveColumn(table.numberOfColumns - 1, toColumn: 0)
    }

    /// Ticked for what the user has selected, not for the row the app has.
    private func isChecked(_ row: Int) -> Bool {
        isSelectionUsers && table.selectedRowIndexes.contains(row)
    }

    private func showChecks() {
        let column = table.column(withIdentifier: Self.checkColumn)
        guard column >= 0 else { return }
        table.enumerateAvailableRowViews { _, row in
            (table.view(atColumn: column, row: row, makeIfNecessary: false) as? CheckCellView)?
                .box.state = isChecked(row) ? .on : .off
        }
        let all = !items.isEmpty && isSelectionUsers && table.selectedRowIndexes.count == items.count
        table.tableColumns[column].title = all ? "\u{2611}" : "\u{2610}"
        table.headerView?.needsDisplay = true
    }

    private func check(_ sender: NSButton) {
        let row = table.row(for: sender)
        guard items.indices.contains(row), isListingCurrent else { return }
        // A selection the app made is not added to: it was never ticked.
        var rows = isSelectionUsers ? table.selectedRowIndexes : []
        if sender.state == .on { rows.insert(row) } else { rows.remove(row) }
        chose(rows)
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard tableColumn.identifier == Self.checkColumn, isListingCurrent else { return }
        let all = isSelectionUsers && table.selectedRowIndexes.count == items.count
        chose(all ? [] : IndexSet(items.indices))
    }

    /// A selection made by the user through a check box.
    private func chose(_ rows: IndexSet) {
        view.window?.makeFirstResponder(table)
        let wasUpdating = isUpdating
        isUpdating = true
        table.selectRowIndexes(rows, byExtendingSelection: false)
        isUpdating = wasUpdating
        userSelected()
        restoring = nil
        isSelectionUsers = true
        reportSelection()
    }

    // MARK: - Tags

    /// The standard tags, then the others that items here have.
    var tagChoices: [FileTag] {
        let standard = Set(FileTag.standard.map(\.name))
        var seen = standard
        let others = details.tags.values.flatMap { $0 }.filter { seen.insert($0.name).inserted }
        return FileTag.standard + others.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func redraw(_ url: URL) {
        guard let row = row(of: url) else { return }
        table.reloadData(forRowIndexes: [row], columnIndexes: IndexSet(table.tableColumns.indices))
    }

    private func redrawAll() {
        table.reloadData(
            forRowIndexes: IndexSet(items.indices), columnIndexes: IndexSet(table.tableColumns.indices)
        )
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
        // A sort by a column out of sight would not say what it is.
        if column.isHidden, column.identifier.rawValue == state.sort.key.rawValue {
            sort(by: FileSortDescriptor(key: .name, ascending: true, foldersFirst: state.sort.foldersFirst))
        }
        // Cells are only made for shown columns.
        redrawAll()
        viewAdjusted()
    }

    @objc private func toggleFoldersFirst() {
        state.sort.foldersFirst.toggle()
        viewAdjusted()
    }

    /// Brings the table in line with `state`, keeping selection and scroll within a folder.
    func update() {
        // Going elsewhere: nothing more is added up for here.
        if folder != state.history.current { details.leave() }
        guard let listed = state.listedFolder else { return }
        // `state` also reports changes that leave the listing alone, such as leaving a folder.
        let isNewListing = listed != folder || state.revision != revision
        guard isNewListing || detailsChanged, !table.isTrackingClick else { return }
        detailsChanged = false
        if isNewListing { details.relisted() }
        revision = state.revision
        table.cancelRenameClick()
        let isNewFolder = listed != folder
        if isNewFolder {
            // Gone elsewhere with a name typed: it is applied, while the rows are still its own.
            renameEditor.finish(commit: true)
            selectionTicket += 1
            pending = nil
        }
        isUpdating = true
        defer {
            isRefreshing = false
            isUpdating = false
            reportSelection()
            if isNewListing, state.isDetailed { details.read(state.items) }
        }
        let selected = Set(table.selectedRowIndexes.map { items[$0].url })
        let oldURLs = items.map(\.url)
        folder = listed
        if isNewFolder {
            details.leave()
            applyView()
            if let position = state.positionToRestore {
                state.positionToRestore = nil
                restoring = (
                    listed.lexicalPath, position.selection.map(\.path),
                    position.topRow.map { WindowState.Scroll(path: $0.path, offset: position.offset) }
                )
            }
        }
        items = details.decorate(state.items, by: state.sort)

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
        followRename()
        applyPending()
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

    /// The same, for the history; nil while the rows are not those of the folder we are in.
    private var position: FolderPosition? {
        guard folder == state.history.current, state.listingError == nil else { return nil }
        let scroll = scrollPosition
        return FolderPosition(
            topRow: scroll.map { URL(filePath: $0.path) }, offset: scroll?.offset ?? 0,
            selection: selectedItems.map(\.url)
        )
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
        showChecks()
        onSelectionChange?(table.selectedRowIndexes.filter(items.indices.contains).map { items[$0] })
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating else { return }
        userSelected()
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

    /// The user has asked for the folder to be read again, as it is or with other items shown.
    func willRefresh() {
        isRefreshing = true
    }

    private func userSelected() {
        selectionTicket += 1
        pending = nil
    }

    // MARK: - After an operation

    var selectedItems: [FileItem] {
        table.selectedRowIndexes.filter(items.indices.contains).map { items[$0] }
    }

    /// True if the rows are those of the folder we are in.
    var isListingCurrent: Bool { folder == state.history.current && state.listingError == nil }

    /// Every file name shown.
    var listedNames: [String] { items.map(\.url.lastPathComponent) }

    /// Selects `urls` as soon as they are listed, and then, if asked, starts renaming the first.
    /// Does nothing if the user has selected something or gone elsewhere since `ticket`.
    func selectWhenListed(_ urls: [URL], ticket: Int, rename: Bool = false) {
        guard ticket == selectionTicket, !urls.isEmpty else { return }
        pending = (urls, rename)
        applyPending()
    }

    private func applyPending() {
        guard let pending else { return }
        let rows = pending.urls.compactMap(row(of:))
        guard let first = rows.first else { return }
        if rows.count == pending.urls.count { self.pending = nil }
        select(rows: IndexSet(rows))
        table.scrollRowToVisible(first)
        if pending.rename, !holdsFocusElsewhere() { beginRename(items[first].url) }
    }

    /// The row to select when those in `removed` are about to go: the first one after them, else
    /// the last one before them.
    static func rowToSelect(afterRemoving removed: IndexSet, count: Int) -> Int? {
        guard let first = removed.first, let last = removed.last else { return nil }
        if last + 1 < count { return last + 1 }
        return (0..<first).reversed().first
    }

    /// Moves the selection off the selected rows, which are about to be removed.
    func selectNeighbourOfSelection() {
        let row = Self.rowToSelect(afterRemoving: table.selectedRowIndexes, count: items.count)
        select(rows: row.map { [$0] } ?? [])
        if let row { table.scrollRowToVisible(row) }
    }

    // MARK: - Renaming

    private var nameColumn: Int {
        table.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
    }

    private func nameFrame(row: Int) -> NSRect {
        table.frameOfCell(atColumn: nameColumn, row: row)
    }

    private func isOnName(_ point: NSPoint, row: Int) -> Bool {
        guard items.indices.contains(row) else { return false }
        let cell = nameFrame(row: row)
        let text = (items[row].name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 0)])
        return point.x >= cell.minX + 24 && point.x <= min(cell.maxX, cell.minX + 28 + text.width)
    }

    var isRenaming: Bool { renameEditor.url != nil }

    /// Puts an editor over the name of `url`; `typed` is what to start from, after a name that
    /// could not be used.
    func beginRename(_ url: URL, typed: String? = nil) {
        guard isListingCurrent, let row = row(of: url), view.window != nil else { return }
        renameEditor.finish(commit: true)
        table.cancelRenameClick()
        // Selected already, it stays whoever's it was.
        if table.selectedRowIndexes != [row] { select(rows: [row]) }
        table.scrollRowToVisible(row)
        let item = items[row]
        let name = item.url.lastPathComponent
        let text = typed ?? name
        // A folder's dots are part of its name.
        let base = item.isDirectory ? text : UniqueName.split(text).0
        renameEditor.begin(
            item.url, text: text, selecting: (base as NSString).length, in: table, frame: nameFrame(row: row)
        )
    }

    /// Keeps the editor over its item as the rows change; the edit ends only if the item has gone.
    private func followRename() {
        guard let url = renameEditor.url else { return }
        if state.listingError == nil, let row = row(of: url) {
            renameEditor.move(to: nameFrame(row: row))
        } else {
            renameEditor.finish(commit: false)
        }
    }

    private func select(rows: IndexSet) {
        let wasUpdating = isUpdating
        isUpdating = true
        table.selectRowIndexes(rows, byExtendingSelection: false)
        isUpdating = wasUpdating
        isSelectionUsers = false
        if !isUpdating { reportSelection() }
    }

    /// Selects the file at `url`, if it is listed.
    func select(_ url: URL) {
        if let row = row(of: url) { select(row: row) }
    }

    private func select(row: Int) {
        select(rows: [row])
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
        let item = items[table.clickedRow]
        if item.isDirectory, NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            onOpenInWindow(item.url)
        } else {
            state.open(item)
        }
    }

    // MARK: - Tabs

    /// The folder in `row`, to open elsewhere.
    private func folderURL(row: Int) -> URL? {
        guard folder == state.history.current, items.indices.contains(row), items[row].isDirectory else { return nil }
        return items[row].url
    }

    /// ⌘-click on a folder's icon or name opens it in a new tab; elsewhere on the row it selects.
    private func openInTab(at point: NSPoint, needsName: Bool) -> Bool {
        let row = table.row(at: point)
        guard let url = folderURL(row: row) else { return false }
        if needsName {
            let cell = nameFrame(row: row)
            let text = (items[row].name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 0)])
            guard point.x >= cell.minX, point.x <= min(cell.maxX, cell.minX + 28 + text.width) else { return false }
        }
        onOpenInTab(url)
        return true
    }

    /// The single selected folder, for ⌥Enter.
    var selectedFolder: URL? {
        let selected = selectedItems
        return isListingCurrent && selected.count == 1 && selected[0].isDirectory ? selected[0].url : nil
    }

    /// Ends what is under way, as the tab goes out of sight.
    func leaveScreen() {
        renameEditor.finish(commit: true)
        table.cancelRenameClick()
        spring.cancel()
        details.leave()
    }

    /// The view options are the app's: a tab coming forward takes those of the one before.
    func adoptViewOptions(from other: FileTableViewController) {
        if other.calculatesSizes != calculatesSizes { toggleSizes() }
        if other.showsBadges != showsBadges { toggleBadges() }
        if other.showsCheckBoxes != showsCheckBoxes { toggleCheckBoxes() }
    }

    // MARK: - Data source and delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        // A folder is spelled as one, which a symlink to one is not; the sidebar goes by that.
        let hint: URL.DirectoryHint = items[row].isDirectory ? .isDirectory : .notDirectory
        return PasteboardController.item(for: URL(filePath: items[row].url.path, directoryHint: hint))
    }

    func tableView(
        _ tableView: NSTableView, draggingSession session: NSDraggingSession,
        willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet
    ) {
        table.dragBegan()
    }

    /// The folder row under the drag, if it is over one.
    private func folderRow(under info: any NSDraggingInfo) -> Int? {
        let row = table.row(at: table.convert(info.draggingLocation, from: nil))
        guard items.indices.contains(row), items[row].isDirectory, !items[row].isPackage else { return nil }
        return row
    }

    private func dropPlan(_ info: any NSDraggingInfo, row: Int?) -> FileDrop.Plan? {
        FileDrop.plan(info, into: DropPolicy.destination(
            hovered: row.map { items[$0].url }, isFolder: row != nil, current: state.history.current
        ))
    }

    func tableView(
        _ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard isListingCurrent else {
            spring.cancel()
            return []
        }
        let folder = folderRow(under: info)
        spring.hover(folder.map { items[$0].url }, dragging: info) { [state] in state.navigate(to: $0) }
        // A folder row, or else the table as a whole.
        tableView.setDropRow(folder ?? -1, dropOperation: .on)
        return dropPlan(info, row: folder)?.drag ?? []
    }

    func tableView(
        _ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        spring.cancel()
        guard isListingCurrent, let plan = dropPlan(info, row: folderRow(under: info)) else { return false }
        onDrop(plan)
        return true
    }

    /// Shows a sort chosen elsewhere in the header, which then sets `state`.
    func sort(by descriptor: FileSortDescriptor) {
        state.sort.foldersFirst = descriptor.foldersFirst
        table.sortDescriptors = [NSSortDescriptor(key: descriptor.key.rawValue, ascending: descriptor.ascending)]
        viewAdjusted()
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !isApplyingView, let chosen = tableView.sortDescriptors.first, let key = chosen.key.flatMap(SortKey.init) else { return }
        state.sort = FileSortDescriptor(key: key, ascending: chosen.ascending, foldersFirst: state.sort.foldersFirst)
        viewAdjusted()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let identifier = tableColumn?.identifier else { return nil }
        let reused = tableView.makeView(withIdentifier: identifier, owner: nil)
        if identifier == Self.checkColumn {
            let cell = reused as? CheckCellView ?? CheckCellView(identifier: identifier)
            cell.onClick = { [weak self] in self?.check($0) }
            cell.box.state = isChecked(row) ? .on : .off
            cell.box.setAccessibilityIdentifier("check-\(items[row].name)")
            return cell
        }
        guard let key = SortKey(rawValue: identifier.rawValue) else { return nil }
        let item = items[row]
        // Badges wait for the complete listing, so as not to hold up the first paint.
        let badge = showsBadges && state.isDetailed && (key == .name || key == .kind) ? details.badge(for: item) : nil
        if key == .name {
            let cell = reused as? NameCellView ?? NameCellView(identifier: identifier)
            cell.configure(item, icons: icons, isCut: isCut(item.url), badge: badge)
            return cell
        }
        let cell = reused as? TextCellView ?? TextCellView(identifier: identifier)
        cell.textField?.alignment = key == .size ? .right : .left
        let text = switch key {
        case .dateModified: Formatters.date(item.dateModified)
        case .dateCreated: Formatters.date(item.dateCreated)
        case .dateAdded: Formatters.date(item.dateAdded)
        case .fileExtension: item.fileExtension
        case .kind: badge?.kindText ?? item.kind
        case .size: Formatters.size(item)
        case .tags: item.tagText
        case .name: item.name
        }
        cell.configure(text, dimmed: item.isHidden || isCut(item.url))
        cell.textField?.setAccessibilityIdentifier("\(key.rawValue)-\(item.name)")
        return cell
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        tableColumn?.identifier.rawValue == SortKey.name.rawValue ? items[row].name : nil
    }
}
