import AppKit
import ExplorerCore
import os

/// Per-window model: where we are and what is listed there. Views follow through `onChange`.
@MainActor final class BrowserState {
    private(set) var history: NavigationHistory
    private(set) var items: [FileItem] = []
    private(set) var listingError: ListingError?
    /// The folder `items` and `listingError` belong to. Lags `history.current` while it loads.
    private(set) var listedFolder: URL?
    /// What to select in a newly listed folder if it is there: the folder just left, or the
    /// file asked for.
    private(set) var selectionHint: URL?
    /// True once `items` have their metadata, the last pass of a load.
    private(set) var isDetailed = false

    var sort: FileSortDescriptor {
        didSet {
            guard sort != oldValue, !isAdopting else { return }
            resort()
        }
    }

    /// The sort of folders that have none of their own.
    var defaultSort: FileSortDescriptor {
        didSet {
            if persists { UserDefaults.standard.set(try? JSONEncoder().encode(defaultSort), forKey: "sort") }
        }
    }
    private var isAdopting = false

    /// A folder's own sort, or nil; asked on going there, so that it is listed in that order.
    var folderSort: ((URL) -> FileSortDescriptor?)?
    /// Where the list of the folder shown is, to be found there again.
    var position: (() -> FolderPosition?)?
    /// Where to put the list of the folder gone to; the table takes it.
    var positionToRestore: FolderPosition?
    private var memory = PositionMemory()

    /// A background or closed tab: nothing is watched or listed for it until it is shown again.
    private(set) var isSuspended = false

    func suspend() {
        isSuspended = true
        stopWatching()
    }

    /// Without `reloading`, the caller does the listing.
    func activate(reloading: Bool = true) {
        guard isSuspended else { return }
        isSuspended = false
        if reloading { reload() }
    }

    var showHidden: Bool {
        didSet {
            guard showHidden != oldValue else { return }
            if persists { UserDefaults.standard.set(showHidden, forKey: "showHidden") }
            reload()
        }
    }

    var onChange: (() -> Void)?
    /// A change of the folder left its listing as it was, though tags may not be.
    var onSameListing: (() -> Void)?
    /// A load's listing has just been published; `detailed` if it is the one with metadata.
    var onListed: ((_ detailed: Bool) -> Void)?
    /// A file to select in the folder that is already listed.
    var onReveal: ((URL) -> Void)?
    /// The user tried to open a symlink whose target is gone. The window that owns us says so.
    var onBrokenLink: (() -> Void)?
    /// No application would open the item.
    var onOpenFailed: ((FileItem) -> Void)?

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Explorer", category: "browser")

    /// The running load, until it has published what it will.
    private var loading: Task<Void, Never>?
    /// A change that waits for the quiet time after a slow listing to end.
    private var deferred: Task<Void, Never>?
    /// Changes are not listed before this.
    private var quietUntil: ContinuousClock.Instant?

    /// The time, and waiting for it. Tests stand in their own.
    struct Pacing: Sendable {
        var now: @MainActor @Sendable () -> ContinuousClock.Instant = { .now }
        var sleep: @MainActor @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    }

    /// A listing that takes longer than this is followed by a quiet time, in which further changes
    /// are gathered into one.
    static let slowListing = Duration.milliseconds(300)
    static let quietTime = Duration.seconds(1)

    typealias MakeWatcher = @MainActor (URL, @escaping @Sendable (FolderWatcher.Event) -> Void) -> any FolderWatching

    private let pacing: Pacing
    private let makeWatcher: MakeWatcher

    /// The running load's two listing passes, cancelled when another load supersedes them.
    private var listings: [Task<Result<[FileItem], ListingError>, Never>] = []

    /// Watches the folder at `watchedPath`, from before it is listed.
    private var watcher: (any FolderWatching)?
    private var watchedPath: String?
    /// Bumped whenever the watcher is replaced or stopped, so that a late event is ignored.
    private var watch = 0
    /// True if the folder has changed since the running load started.
    private var hasChanged = false

    /// False in UI tests, which must not depend on or change the user's settings.
    private let persists: Bool
    /// Bumped by every load, so a slow one cannot overwrite a newer one.
    private var generation = 0
    /// Bumped whenever `items` is replaced, so a slow re-sort cannot bring back old ones.
    private(set) var revision = 0

    convenience init(start: URL, persists: Bool) {
        self.init(history: NavigationHistory(start: start), persists: persists)
    }

    init(
        history: NavigationHistory, persists: Bool, pacing: Pacing = Pacing(),
        makeWatcher: @escaping MakeWatcher = { FolderWatcher(folder: $0, handler: $1) }
    ) {
        self.history = history
        self.persists = persists
        self.pacing = pacing
        self.makeWatcher = makeWatcher
        let saved = persists ? UserDefaults.standard.data(forKey: "sort") : nil
        defaultSort = saved.flatMap { try? JSONDecoder().decode(FileSortDescriptor.self, from: $0) } ?? .default
        sort = defaultSort
        showHidden = persists && UserDefaults.standard.bool(forKey: "showHidden")
    }

    func navigate(to url: URL) { move { $0.visit(url, leaving: $1) } }
    func goBack() { move { _ = $0.goBack(leaving: $1) } }
    func goForward() { move { _ = $0.goForward(leaving: $1) } }
    // Up selects the folder come from, rather than restoring.
    func goUp() { move(restores: false) { _ = $0.goUp(leaving: $1) } }

    /// Follows a volume to its new mount point, in the history too.
    func relocate(from old: URL, to new: URL) {
        let previous = history.current
        history.relocate(from: old, to: new)
        selectionHint = selectionHint.map { $0.relocated(from: old, to: new) ?? $0 }
        onChange?()
        if history.current != previous { reload() }
    }

    /// The first load of a relaunch. The listing follows the resolution off the main thread, so
    /// that it starts as early as any other. `resolved` is told before anything is shown. Going
    /// elsewhere meanwhile drops both.
    func resume(
        _ resolving: Task<WindowState.Resolution, Never>,
        resolved: @escaping (WindowState.Resolution) -> Void
    ) {
        watchCurrentFolder()
        load(after: resolving, resolved: resolved)
    }

    /// Shows the folder containing `file`, with the file selected.
    func reveal(_ file: URL) {
        navigate(to: file.deletingLastPathComponent())
        selectionHint = file
        positionToRestore = nil
        // Otherwise the listing is still to come, and selects it then.
        if listedFolder == history.current { onReveal?(file) }
    }

    /// Lists the current folder, and from then on again whenever it changes.
    func reload() {
        guard !isSuspended else { return }
        // A listing that failed may have left nothing to watch, so try again.
        if watchedPath != history.current.lexicalPath || listingError != nil { watchCurrentFolder() }
        load()
    }

    func stopWatching() {
        watch += 1
        watcher?.stop()
        watcher = nil
        watchedPath = nil
        hasChanged = false
        deferred?.cancel()
        deferred = nil
        quietUntil = nil
    }

    private func watchCurrentFolder() {
        stopWatching()
        guard !isSuspended else { return }
        let watch = watch
        let folder = history.current
        // Whether it has changed or gone, the listing is what tells.
        let watcher = makeWatcher(folder) { [weak self] _ in
            Task { @MainActor in
                // One that was on its way when the watcher was replaced says nothing.
                guard let self, watch == self.watch else { return }
                self.folderChanged()
            }
        }
        watcher.start()
        self.watcher = watcher
        watchedPath = folder.lexicalPath
    }

    /// One load at a time for changes; those that arrive meanwhile are covered by one more, as are
    /// those in the quiet time after a slow one.
    func folderChanged() {
        guard listings.isEmpty else {
            hasChanged = true
            return
        }
        guard deferred == nil else { return }
        let wait = quietUntil.map { pacing.now().duration(to: $0) } ?? .zero
        guard wait > .zero else {
            load(isChange: true)
            return
        }
        deferred = Task { [weak self, pacing] in
            guard (try? await pacing.sleep(wait)) != nil, !Task.isCancelled else { return }
            self?.deferred = nil
            self?.load(isChange: true)
        }
    }

    /// Returns once no load is running or waiting. For tests.
    func settle() async {
        while let task = deferred ?? loading {
            await task.value
            // A cancelled or superseded task may still be the one held for a moment.
            await Task.yield()
        }
    }

    /// Returns once changes of the current folder are being watched for. For tests.
    func watching() async {
        await watcher?.started()
    }

    /// Lists the current folder off the main thread in two concurrent passes: names, so the folder
    /// paints quickly, and the same entries with their metadata. They are applied in that order.
    /// A load for a change (`isChange`) publishes nothing if the listing is the one already shown;
    /// one that was asked for is always published.
    private func load(
        isChange: Bool = false,
        after resolving: Task<WindowState.Resolution, Never>? = nil,
        resolved: ((WindowState.Resolution) -> Void)? = nil
    ) {
        listings.forEach { $0.cancel() }
        deferred?.cancel()
        deferred = nil
        hasChanged = false
        generation += 1
        let generation = generation
        let current = history.current
        let showHidden = showHidden
        let sort = sort
        // A folder already on screen keeps its metadata until the new listing is complete.
        let namesFirst = current != listedFolder

        // Detached, so the listing starts even while the main thread is busy, as during launch.
        let names = namesFirst ? Task.detached(priority: .userInitiated) {
            let folder = await resolving?.value.folder(saved: current) ?? current
            return await Self.list(folder, showHidden: showHidden, sort: sort, detailed: false)
        } : nil
        // What is shown in the end must be read with the watcher running, so that no change is
        // missed. The names need not wait for it.
        let full = Task.detached(priority: .userInitiated) { [watcher] in
            await watcher?.started()
            let folder = await resolving?.value.folder(saved: current) ?? current
            return await Self.list(folder, showHidden: showHidden, sort: sort, detailed: true)
        }

        listings = [names, full].compactMap { $0 }
        let started = pacing.now()

        loading = Task {
            // A finished task holds on to its result, so let go of the handles.
            defer {
                if generation == self.generation {
                    listings = []
                    loading = nil
                    if hasChanged { folderChanged() }
                }
            }
            var folder = current
            if let resolving {
                let resolution = await resolving.value
                guard generation == self.generation else { return }
                folder = resolution.folder(saved: current)
                follow(resolution, from: current)
                resolved?(resolution)
                onChange?()
            }
            if let names {
                let listed = await names.value
                guard await apply(listed, of: folder, detailed: false, sortedBy: sort, generation: generation) else {
                    return
                }
                onListed?(false)
            }
            let listed = await full.value
            if generation == self.generation {
                let now = pacing.now()
                quietUntil = started.duration(to: now) > Self.slowListing ? now + Self.quietTime : nil
            }
            guard await apply(
                listed, of: folder, detailed: true, sortedBy: sort, generation: generation, skipsSame: isChange
            ) else { return }
            onListed?(true)
        }
    }

    private func follow(_ resolution: WindowState.Resolution, from saved: URL) {
        switch resolution {
        case .saved: return
        case .moved(let url): history.relocate(from: saved, to: url)
        case .fallback(let url): history.replaceCurrent(url)
        }
        // The watcher is on the folder that has gone. The listing was read without one on the new
        // folder, so read it once more.
        watchCurrentFolder()
        hasChanged = true
    }

    func open(_ item: FileItem) {
        if item.isBrokenSymlink {
            onBrokenLink?()
        } else if item.isDirectory {
            navigate(to: item.url)
        } else if !NSWorkspace.shared.open(item.url) {
            Self.log.error("could not open \(item.url.path, privacy: .private)")
            onOpenFailed?(item)
        }
    }

    private func move(restores: Bool = true, _ change: (inout NavigationHistory, FolderPosition?) -> Void) {
        let previous = history.current
        let leaving = position?()
        change(&history, leaving)
        guard history.current != previous else { return }
        if let leaving { memory.remember(leaving, for: previous) }
        positionToRestore = restores ? history.entryPosition ?? memory.position(for: history.current) : nil
        if let folderSort {
            isAdopting = true
            sort = folderSort(history.current) ?? defaultSort
            isAdopting = false
        }
        selectionHint = previous
        onChange?()
        reload()
    }

    /// Publishes a listing unless a newer load has started, or, with `skipsSame`, it says nothing
    /// new. False if there is nothing more to do.
    private func apply(
        _ result: Result<[FileItem], ListingError>, of folder: URL, detailed: Bool,
        sortedBy used: FileSortDescriptor, generation: Int, skipsSame: Bool = false
    ) async -> Bool {
        var listed: [FileItem] = []
        var error: ListingError?
        switch result {
        case .success(let success): listed = success
        case .failure(let failure): error = failure
        }
        // The sort may have changed while we were away.
        var used = used
        while used != sort {
            used = sort
            listed = await Self.sorted(listed, by: used)
        }
        guard generation == self.generation else { return false }
        // Whole items, so that no change that would show is missed, and both are sorted alike.
        if skipsSame, folder == listedFolder, detailed == isDetailed, error == listingError, listed == items {
            onSameListing?()
            return error == nil
        }
        listedFolder = folder
        isDetailed = detailed
        items = listed
        listingError = error
        revision += 1
        onChange?()
        return error == nil
    }

    private func resort() {
        let (generation, revision, sort, items) = (generation, revision, sort, items)
        Task {
            let sorted = await Self.sorted(items, by: sort)
            guard generation == self.generation, revision == self.revision, sort == self.sort else { return }
            self.items = sorted
            self.revision += 1
            onChange?()
        }
    }

    @concurrent private static func sorted(_ items: [FileItem], by sort: FileSortDescriptor) async -> [FileItem] {
        items.sorted(by: sort)
    }

    @concurrent private static func list(
        _ folder: URL, showHidden: Bool, sort: FileSortDescriptor, detailed: Bool
    ) async -> Result<[FileItem], ListingError> {
        do throws(ListingError) {
            // A superseded load's result is thrown away, so stop as soon as it shows.
            guard !Task.isCancelled else { throw .cancelled }
            let items = detailed
                ? try DirectoryLister.list(folder, showHidden: showHidden)
                : try DirectoryLister.listNames(folder, showHidden: showHidden)
            guard !Task.isCancelled else { throw .cancelled }
            return .success(items.sorted(by: sort))
        } catch {
            return .failure(error)
        }
    }
}
