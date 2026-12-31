import AppKit
import ExplorerCore

/// One tab's own model and list. Its place in the strip, pin and colour are in the `TabModel`.
@MainActor final class TabContent {
    let id: UUID
    let state: BrowserState
    let table: FileTableViewController
    /// The bookmark of the folder at `path`, made off the main thread as soon as we are there.
    var bookmark: (path: String, data: Data?)?
    /// Where to resume, until the tab is first shown.
    private(set) var saved: WindowState?
    private(set) var isStarted = false

    /// With `history`, a copy of another tab's; else where `tab` was.
    init(tab: Tab, history: NavigationHistory?, persists: Bool, views: FolderViews) {
        id = tab.id
        saved = history == nil ? tab.place : nil
        state = BrowserState(history: history ?? tab.place.history, persists: persists)
        table = FileTableViewController(state: state, persists: persists, views: views)
        if history == nil { bookmark = (tab.place.path, tab.place.bookmark) }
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

    /// Where the tab is now.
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
