import AppKit
import ExplorerCore

/// Owns the windows: opening, closing and moving tabs between them, Recently Closed, tab colours,
/// and keeping all of it across launches.
@MainActor final class WindowManager {
    private static let key = "workspace"
    /// Where M2 kept its one window.
    private static let legacyKey = "windowState"
    private static let interval = Duration.seconds(1)

    let options: LaunchOptions
    let operations: OperationsController
    let keepAwake: KeepAwake
    let templates: TemplatesMenu
    let terminal: TerminalLauncher
    let views: FolderViews
    var persists: Bool { !options.uiTest }

    /// The user's state, in Application Support; a UI test has none.
    private let file: URL?
    /// The throwaway suite a UI test names, which stands in for the file.
    private let suite: UserDefaults?
    private let loading: Task<WorkspaceState?, Never>

    private var windows: [BrowserWindowController] = []
    private var closed = ClosedItemsStore()
    /// The last window to be closed, which opening the app again brings back.
    private var lastWindow: WorkspaceState.Window?
    private var isStarted = false
    private var bench = BenchProbe()

    private var scheduled: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    /// What is stored, so as to write only changes.
    private var stored: WorkspaceState?

    private let badges = ProjectBadgeCache()
    private let colorRules = TabColorRules()
    private var colors: [String: TabColor] = [:]
    private var lookingUp: Set<String> = []

    init(
        options: LaunchOptions, operations: OperationsController, keepAwake: KeepAwake,
        templates: TemplatesMenu, terminal: TerminalLauncher
    ) {
        self.options = options
        self.operations = operations
        self.keepAwake = keepAwake
        self.templates = templates
        self.terminal = terminal
        views = FolderViews(persists: !options.uiTest)
        let file = options.uiTest ? nil : WorkspaceState.defaultFile
        let suiteName = options.uiTest ? options.stateSuite : nil
        self.file = file
        suite = suiteName.flatMap { UserDefaults(suiteName: $0) }
        // M2's window becomes a window of one tab.
        let legacy = (file == nil ? suite : .standard)?.data(forKey: Self.legacyKey)
        let data = suite?.data(forKey: Self.key)
        loading = Task.detached(priority: .userInitiated) {
            if let file, let state = WorkspaceState.load(from: file) { return state }
            if let data { return WorkspaceState.decode(data) }
            guard let place = legacy.flatMap(WindowState.decode)?.first else { return nil }
            return WorkspaceState(windows: [.init(tabs: TabModel(tabs: [Tab(place: place)]))])
        }
    }

    func start() {
        operations.onRunningChange = { [weak self] running in
            self?.keepAwake.operationsRunning = running
            self?.windows.forEach { $0.showWorking(running) }
        }
        keepAwake.onChange = { [weak self] in self?.windows.forEach { $0.showKeepAwake() } }
        operations.clipboard.onCutChange = { [weak self] in self?.windows.forEach { $0.redrawCut() } }
        Task {
            let saved = await loading.value
            closed = saved?.recentlyClosed ?? ClosedItemsStore()
            var restored = saved?.windows ?? []
            if let path = options.openPath, var front = restored.popLast() {
                if let tab = front.tabs.active {
                    // In a split tab, the pane that was active.
                    let second = tab.split.flatMap { $0.isSecondActive ? $0 : nil }
                    var history = (second?.second ?? tab.place).history
                    history.visit(path)
                    let place = WindowState(history: history, bookmark: nil, selection: [], scroll: nil)
                    if var split = second {
                        split.second = place
                        front.tabs.setSplit(split, tab.id)
                    } else {
                        front.tabs.setPlace(place, tab.id)
                    }
                }
                restored.append(front)
            }
            closed.removeWindows(sharing: Set(restored.flatMap { $0.tabs.tabs.map(\.id) }))
            if restored.isEmpty { restored = [Self.window(at: options.openPath ?? .homeDirectory)] }
            isStarted = true
            // Back to front, so that the last ends up in front.
            restored.forEach { open($0) }
            NSApp.activate()
        }
    }

    private static func window(at folder: URL) -> WorkspaceState.Window {
        .init(tabs: TabModel(tabs: [tab(at: folder)]))
    }

    static func tab(at folder: URL) -> Tab {
        let history = NavigationHistory(start: folder)
        return Tab(place: WindowState(history: history, bookmark: nil, selection: [], scroll: nil))
    }

    // MARK: - Windows

    private var liveIDs: Set<UUID> { Set(windows.flatMap(\.tabIDs)) }

    var hasNoWindows: Bool { isStarted && windows.isEmpty }

    /// The one in front.
    private var front: BrowserWindowController? {
        NSApp.orderedWindows.lazy.compactMap { window in self.windows.first { $0.window === window } }.first
            ?? windows.last
    }

    @discardableResult
    func open(
        _ state: WorkspaceState.Window, contents: [TabContent] = [], origin: NSPoint? = nil
    ) -> BrowserWindowController {
        let previous = front?.window?.frame
        // A detached tab, which brings its content, is no longer live and keeps its id.
        var state = state
        state.tabs = state.tabs.reidentified(avoiding: liveIDs)
        let controller = BrowserWindowController(manager: self, tabs: state.tabs, contents: contents)
        if let window = controller.window {
            if options.uiTest {
                window.isRestorable = false
                window.setFrame(NSRect(x: 100, y: 100, width: 1200, height: 800), display: false)
            } else if let frame = state.frame, NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) {
                window.setFrame(frame, display: false)
            } else if let previous {
                window.setFrame(previous.offsetBy(dx: 30, dy: -30), display: false)
            } else {
                window.center()
                // Where M2's window was.
                window.setFrameUsingName("browser")
            }
            if let origin {
                window.setFrameOrigin(origin)
            } else if options.uiTest, let previous {
                window.setFrameOrigin(NSPoint(x: previous.minX + 30, y: previous.minY - 30))
            }
        }
        windows.append(controller)
        controller.showWindow(nil)
        controller.showActiveTab(bench: bench)
        bench = nil
        scheduleSave()
        return controller
    }

    /// ⌘N.
    func newWindow(at folder: URL = .homeDirectory) {
        guard isStarted else { return }
        open(Self.window(at: folder))
        NSApp.activate()
    }

    func reopenLastWindow() {
        // A UI test that keeps nothing goes back to where it started.
        guard !options.uiTest || suite != nil, let last = lastWindow else {
            return newWindow(at: options.openPath ?? .homeDirectory)
        }
        // Back on screen, it is no longer closed.
        if case .window(let newest) = closed.items.first, newest.tabs.tabs.map(\.id) == last.tabs.tabs.map(\.id) {
            _ = closed.take()
        }
        open(last)
        NSApp.activate()
    }

    func windowWillClose(_ controller: BrowserWindowController) {
        guard let index = windows.firstIndex(where: { $0 === controller }) else { return }
        let state = controller.snapshot
        if !state.tabs.tabs.isEmpty {
            closed.add(.window(state))
            if windows.count == 1 { lastWindow = state }
        }
        // Let go of it once it is done closing.
        windows.remove(at: index)
        Task { @MainActor in _ = controller }
        scheduleSave()
    }

    /// A tab has been dropped: in its own strip, in another window's, or elsewhere.
    func drop(_ id: UUID, from source: BrowserWindowController, at point: NSPoint) {
        let ordered = NSApp.orderedWindows.compactMap { window in windows.first { $0.window === window } }
        if let target = ordered.first(where: { $0.stripContains(point) }) {
            let index = target.stripIndex(at: point, excluding: id)
            if target === source { return source.move(id, to: index) }
            // Checked first: a tab detached and then not taken would be lost.
            guard !target.tabIDs.contains(id), let (tab, content) = source.detach(id) else { return }
            target.insert(tab, content: content, at: index)
            target.window?.makeKeyAndOrderFront(nil)
        } else {
            // The only tab of a window has nowhere else to go.
            guard source.tabCount > 1, let size = source.window?.frame.size,
                  let (tab, content) = source.detach(id) else { return }
            open(
                .init(tabs: TabModel(tabs: [tab])), contents: content.map { [$0] } ?? [],
                origin: NSPoint(x: point.x - 180, y: point.y - size.height + 18)
            )
        }
        if source.tabCount == 0 { source.window?.close() }
        scheduleSave()
    }

    // MARK: - Recently Closed

    var hasClosedItems: Bool { !closed.items.isEmpty }

    func record(_ item: ClosedItem) {
        closed.add(item)
        scheduleSave()
    }

    func reopenClosed(at index: Int = 0) {
        guard isStarted, let item = closed.take(at: index) else { return }
        switch item {
        case .tab(var tab):
            if liveIDs.contains(tab.id) { tab.id = UUID() }
            if let front {
                front.insert(tab, content: nil, at: nil)
                front.window?.makeKeyAndOrderFront(nil)
            } else {
                open(.init(tabs: TabModel(tabs: [tab])))
            }
        case .window(let window):
            open(window)
        }
        NSApp.activate()
        scheduleSave()
    }

    func fillRecentlyClosed(_ menu: NSMenu) {
        menu.removeAllItems()
        func title(_ tab: Tab) -> String {
            URL(filePath: tab.place.path, directoryHint: .isDirectory).folderTitle(rootName: "Macintosh HD")
        }
        for (index, item) in closed.items.enumerated() {
            let name = switch item {
            case .tab(let tab): title(tab)
            case .window(let window):
                "Window: \(window.tabs.active.map(title) ?? "") (\(window.tabs.tabs.count) tabs)"
            }
            menu.addItem(ActionMenuItem(name) { [weak self] in self?.reopenClosed(at: index) })
        }
        if closed.items.isEmpty { menu.addItem(ActionMenuItem("Nothing Closed", enabled: false) {}) }
        menu.autoenablesItems = false
    }

    // MARK: - Tab colours

    /// The colour the location gives; nil until it has been looked up, after which the strips are
    /// drawn again.
    func automaticColor(for folder: URL) -> TabColor? {
        let path = folder.lexicalPath
        if let color = colors[path] { return color }
        guard lookingUp.insert(path).inserted else { return nil }
        Task {
            let home = URL.homeDirectory
            let root = await TabColorRules.projectRoot(of: folder, home: home, badges: badges)
            colors[path] = colorRules.color(for: folder, projectRoot: root, home: home)
            lookingUp.remove(path)
            windows.forEach { $0.showStrip() }
        }
        return nil
    }

    // MARK: - Keeping it

    private var snapshot: WorkspaceState {
        let order = NSApp.orderedWindows
        let back = windows.sorted {
            (order.firstIndex { [window = $0.window] in $0 === window } ?? Int.max)
                > (order.firstIndex { [window = $1.window] in $0 === window } ?? Int.max)
        }
        var states = back.map(\.snapshot)
        if states.isEmpty, let lastWindow { states = [lastWindow] }
        return WorkspaceState(windows: states, recentlyClosed: closed)
    }

    /// Saves after a moment, together with whatever else changes until then.
    func scheduleSave() {
        guard isStarted, scheduled == nil, file != nil || suite != nil else { return }
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: Self.interval)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        scheduled = nil
        let state = snapshot
        guard state != stored else { return }
        stored = state
        if let file {
            writing = Task.detached(priority: .utility) { [previous = writing] in
                await previous?.value
                try? state.save(to: file)
            }
        } else {
            suite?.set(state.encoded(), forKey: Self.key)
        }
    }

    /// Writes where we are now, and waits, as the app is about to end.
    func saveForQuit() {
        scheduled?.cancel()
        views.flush()
        guard isStarted else { return }
        let state = snapshot
        if let file { try? state.save(to: file) } else { suite?.set(state.encoded(), forKey: Self.key) }
    }
}
