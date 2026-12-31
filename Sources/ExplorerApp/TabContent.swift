import AppKit
import ExplorerCore

/// One independent browser: its model, list and address bar. A tab has one, or two when split.
@MainActor final class Pane {
    let state: BrowserState
    let table: FileTableViewController
    /// Shown only in a split tab; an unsplit one uses the nav bar's.
    let addressBar = AddressBarView()
    private(set) lazy var view = PaneView(addressBar: addressBar, list: table.view)
    /// The bookmark of the folder at `path`, made off the main thread as soon as we are there.
    var bookmark: (path: String, data: Data?)?
    /// Where to resume, until the pane is first shown.
    private(set) var saved: WindowState?
    private(set) var isStarted = false

    /// With `history`, a copy of a live one; else where `place` was.
    init(place: WindowState, history: NavigationHistory?, persists: Bool, views: FolderViews) {
        saved = history == nil ? place : nil
        state = BrowserState(history: history ?? place.history, persists: persists)
        table = FileTableViewController(state: state, persists: persists, views: views)
        if history == nil { bookmark = (place.path, place.bookmark) }
    }

    /// The first listing, once the table is on screen.
    func start() {
        isStarted = true
        guard let saved else { return state.reload() }
        // Kept from the start, so that quitting before the folder is listed loses nothing.
        // A tab that is new, or was closed, has nothing to select or scroll to: the default stands.
        let hasPlace = !saved.selection.isEmpty || saved.scroll != nil
        if hasPlace { table.restore(saved) }
        let home = URL.homeDirectory
        // Detached, so that it starts while the main thread is still busy launching.
        let resolving = Task.detached(priority: .userInitiated) {
            WindowState.resolveFolder(path: saved.path, bookmark: saved.bookmark, home: home)
        }
        state.resume(resolving) { [weak table] resolution in
            var place: WindowState? = saved
            switch resolution {
            case .saved: break
            case .moved(let url): place?.relocate(from: URL(filePath: saved.path, directoryHint: .isDirectory), to: url)
            case .fallback: place = nil
            }
            if hasPlace { table?.restore(place) }
        }
    }

    /// Where the pane is now.
    var place: WindowState {
        if !isStarted, let saved { return saved }
        let place = table.place
        let path = state.history.current.lexicalPath
        return WindowState(
            history: state.history, bookmark: bookmark?.path == path ? bookmark?.data : nil,
            selection: place.selection, scroll: place.scroll
        )
    }

    func relocate(from old: URL, to new: URL) {
        if !isStarted { saved?.relocate(from: old, to: new) }
        state.relocate(from: old, to: new)
    }
}

/// A pane's address bar above its list, with an outline round the active one.
final class PaneView: NSView {
    private let addressBar: NSView
    private let list: NSView
    var isSplit = false {
        didSet {
            addressBar.isHidden = !isSplit
            needsLayout = true
            needsDisplay = true
        }
    }
    var isActive = false { didSet { needsDisplay = true } }

    init(addressBar: NSView, list: NSView) {
        self.addressBar = addressBar
        self.list = list
        super.init(frame: .zero)
        wantsLayer = true
        addressBar.isHidden = true
        addSubview(addressBar)
        addSubview(list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        guard isSplit else { return list.frame = bounds }
        let inner = bounds.insetBy(dx: 2, dy: 2)
        let barHeight: CGFloat = 28
        addressBar.frame = NSRect(
            x: inner.minX + 2, y: inner.maxY - barHeight - 2, width: max(0, inner.width - 4), height: barHeight
        )
        list.frame = NSRect(
            x: inner.minX, y: inner.minY, width: inner.width, height: max(0, inner.height - barHeight - 4)
        )
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.borderWidth = isSplit && isActive ? 2 : 0
        layer?.borderColor = NSColor.controlAccentColor.cgColor
    }
}

/// The one or two panes of a tab, keeping their shares of the room as the window changes size.
final class PaneSplitView: NSSplitView, NSSplitViewDelegate {
    var ratio = 0.5
    var onRatioChange: () -> Void = {}
    private static let minimum: CGFloat = 120

    init() {
        super.init(frame: .zero)
        dividerStyle = .thin
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func arrange() {
        let views = arrangedSubviews
        guard views.count == 2 else {
            views.first?.frame = bounds
            return
        }
        let total = max(0, (isVertical ? bounds.width : bounds.height) - dividerThickness)
        let first = (total * ratio).rounded()
        if isVertical {
            views[0].frame = NSRect(x: 0, y: 0, width: first, height: bounds.height)
            views[1].frame = NSRect(x: first + dividerThickness, y: 0, width: total - first, height: bounds.height)
        } else {
            // A split view is flipped, so the first pane is on top.
            views[0].frame = NSRect(x: 0, y: 0, width: bounds.width, height: first)
            views[1].frame = NSRect(x: 0, y: first + dividerThickness, width: bounds.width, height: total - first)
        }
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) { arrange() }

    func splitView(
        _ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int
    ) -> CGFloat { proposed + Self.minimum }

    func splitView(
        _ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int
    ) -> CGFloat { proposed - Self.minimum }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        // Only a drag of the divider names it; a resize of the window keeps the ratio.
        guard notification.userInfo?["NSSplitViewDividerIndex"] != nil, arrangedSubviews.count == 2 else { return }
        let total = (isVertical ? bounds.width : bounds.height) - dividerThickness
        guard total > 0 else { return }
        let frame = arrangedSubviews[0].frame
        let share = Double((isVertical ? frame.width : frame.height) / total)
        guard abs(share - ratio) > 0.001 else { return }
        ratio = min(max(share, SplitState.ratios.lowerBound), SplitState.ratios.upperBound)
        onRatioChange()
    }
}

/// One tab's panes. Its place in the strip, pin and colour are in the `TabModel`.
@MainActor final class TabContent {
    let id: UUID
    private(set) var panes: [Pane]
    private var activeIndex = 0
    /// Nil for one pane.
    private(set) var orientation: SplitState.Orientation?
    private var ratio = 0.5
    var onRatioChange: () -> Void = {}
    private(set) lazy var view = makeView()

    var active: Pane { panes[activeIndex] }
    var other: Pane? { isSplit ? panes[1 - activeIndex] : nil }
    var isSplit: Bool { panes.count == 2 }
    /// The active pane's.
    var state: BrowserState { active.state }
    var table: FileTableViewController { active.table }
    var isStarted: Bool { active.isStarted }

    /// With `history`, a copy of another tab's; else where `tab` was.
    init(tab: Tab, history: NavigationHistory?, persists: Bool, views: FolderViews) {
        id = tab.id
        panes = [Pane(place: tab.place, history: history, persists: persists, views: views)]
        if let split = tab.split {
            panes.append(Pane(
                place: split.second, history: history == nil ? nil : split.second.history,
                persists: persists, views: views
            ))
            orientation = split.orientation
            ratio = split.ratio
            activeIndex = split.isSecondActive ? 1 : 0
        }
    }

    /// The first pane's place; the second's is in `splitState`.
    var place: WindowState { panes[0].place }

    var splitState: SplitState? {
        guard let orientation, isSplit else { return nil }
        return SplitState(
            orientation: orientation, ratio: view.ratio, second: panes[1].place, isSecondActive: activeIndex == 1
        )
    }

    private func makeView() -> PaneSplitView {
        let view = PaneSplitView()
        view.ratio = ratio
        view.isVertical = orientation != .horizontal
        view.onRatioChange = { [weak self] in self?.onRatioChange() }
        panes.forEach { view.addArrangedSubview($0.view) }
        return view
    }

    /// True if `pane` is one of these, and now the active one.
    func activate(_ pane: Pane) -> Bool {
        guard let index = panes.firstIndex(where: { $0 === pane }) else { return false }
        activeIndex = index
        return true
    }

    /// Splits, or turns a split. Returns the pane added, showing the active one's folder.
    func split(_ wanted: SplitState.Orientation, persists: Bool, views: FolderViews) -> Pane? {
        let view = view
        orientation = wanted
        view.isVertical = wanted == .vertical
        defer {
            view.arrange()
            view.needsDisplay = true
        }
        guard !isSplit else { return nil }
        let pane = Pane(place: active.place, history: active.state.history, persists: persists, views: views)
        panes.append(pane)
        view.ratio = 0.5
        view.addArrangedSubview(pane.view)
        return pane
    }

    /// Keeps the active pane and returns the other.
    func unsplit() -> Pane? {
        guard let removed = other else { return nil }
        panes.remove(at: 1 - activeIndex)
        activeIndex = 0
        orientation = nil
        removed.view.removeFromSuperview()
        view.arrange()
        return removed
    }

    /// The outline, and the names that tell the panes apart.
    func showPanes() {
        for pane in panes {
            let isActive = pane === active
            pane.view.isSplit = isSplit
            pane.view.isActive = isActive
            pane.table.accessibilityName = isActive ? "fileTable" : "otherTable"
            pane.addressBar.setAccessibilityIdentifier(isActive ? "addressBar" : "otherAddressBar")
        }
    }

    /// The pane under a point of the window.
    func pane(at point: NSPoint) -> Pane? {
        panes.first { $0.view.bounds.contains($0.view.convert(point, from: nil)) }
    }

    func relocate(from old: URL, to new: URL) {
        panes.forEach { $0.relocate(from: old, to: new) }
    }
}
