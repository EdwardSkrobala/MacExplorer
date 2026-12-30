import AppKit
import ExplorerCore

/// Per-window model: where we are and what is listed there. Views follow through `onChange`.
@MainActor final class BrowserState {
    private(set) var history: NavigationHistory
    private(set) var items: [FileItem] = []
    private(set) var listingError: ListingError?
    /// The folder `items` and `listingError` belong to. Lags `history.current` while it loads.
    private(set) var listedFolder: URL?
    /// The folder the last navigation left, to be selected if the new one contains it.
    private(set) var cameFrom: URL?

    var sort: FileSortDescriptor {
        didSet {
            guard sort != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(sort), forKey: "sort")
            items = items.sorted(by: sort)
            onChange?()
        }
    }

    var showHidden: Bool {
        didSet {
            guard showHidden != oldValue else { return }
            UserDefaults.standard.set(showHidden, forKey: "showHidden")
            reload()
        }
    }

    var onChange: (() -> Void)?

    /// Bumped by every load, so a slow one cannot overwrite a newer one.
    private var generation = 0

    init(start: URL) {
        history = NavigationHistory(start: start)
        let saved = UserDefaults.standard.data(forKey: "sort")
        sort = saved.flatMap { try? JSONDecoder().decode(FileSortDescriptor.self, from: $0) } ?? .default
        showHidden = UserDefaults.standard.bool(forKey: "showHidden")
    }

    func navigate(to url: URL) { move { $0.visit(url) } }
    func goBack() { move { _ = $0.goBack() } }
    func goForward() { move { _ = $0.goForward() } }
    func goUp() { move { _ = $0.goUp() } }

    /// Lists the current folder off the main thread in two passes: names first, so the folder
    /// paints quickly, then the same entries with their metadata.
    func reload() {
        generation += 1
        let generation = generation
        let folder = history.current
        let showHidden = showHidden
        // A folder already on screen keeps its metadata until the new listing is complete.
        let passes = folder == listedFolder ? [true] : [false, true]

        Task {
            for detailed in passes {
                let sort = sort
                let result = await Self.list(folder, showHidden: showHidden, sort: sort, detailed: detailed)
                guard generation == self.generation else { return }
                apply(result, of: folder, sortedBy: sort)
                if case .failure = result { return }
            }
        }
    }

    func open(_ item: FileItem) {
        if item.isBrokenSymlink {
            let alert = NSAlert()
            alert.messageText = "The item can't be opened because the original can't be found."
            if let window = NSApp.keyWindow {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        } else if item.isDirectory {
            navigate(to: item.url)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    private func move(_ change: (inout NavigationHistory) -> Void) {
        let previous = history.current
        change(&history)
        guard history.current != previous else { return }
        cameFrom = previous
        onChange?()
        reload()
    }

    private func apply(_ result: Result<[FileItem], ListingError>, of folder: URL, sortedBy used: FileSortDescriptor) {
        listedFolder = folder
        switch result {
        case .success(let listed):
            items = used == sort ? listed : listed.sorted(by: sort)
            listingError = nil
        case .failure(let error):
            items = []
            listingError = error
        }
        onChange?()
    }

    @concurrent private static func list(
        _ folder: URL, showHidden: Bool, sort: FileSortDescriptor, detailed: Bool
    ) async -> Result<[FileItem], ListingError> {
        do throws(ListingError) {
            let items = detailed
                ? try DirectoryLister.list(folder, showHidden: showHidden)
                : try DirectoryLister.listNames(folder, showHidden: showHidden)
            return .success(items.sorted(by: sort))
        } catch {
            return .failure(error)
        }
    }
}
