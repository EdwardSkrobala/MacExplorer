import AppKit
import ExplorerCore

/// What the rows show that a listing does not say: folder sizes, tags and project badges. All of
/// it is read off the main thread, after the listing is on screen.
@MainActor final class RowDetails {
    /// One each for the app: what a window has worked out serves the next.
    private static let sizeCache = SizeCache()
    private static let badgeCache = ProjectBadgeCache()

    /// Sizes or tags have changed, which may change the order of the rows.
    var onChange: (() -> Void)?
    var onBadge: ((URL) -> Void)?
    var calculatesSizes = false {
        didSet { if !calculatesSizes { stopSizing() } }
    }

    private(set) var tags: [URL: [FileTag]] = [:]
    private var sizes: [URL: Int64] = [:]
    private var badges: [URL: ProjectBadge] = [:]
    /// Folders whose badge has been asked for since the folder was last listed.
    private var asked: Set<URL> = []
    private var tagTask: Task<Void, Never>?
    private var sizeTask: Task<Void, Never>?
    /// What the running or finished sum is about.
    private var summed: [String] = []

    /// Another folder: what is under way is dropped.
    func leave() {
        tagTask?.cancel()
        stopSizing()
        tags = [:]
        sizes = [:]
        badges = [:]
        asked = []
    }

    /// The folder has been listed again, so badges are looked up anew as rows are drawn.
    func relisted() {
        asked = []
    }

    /// Reads tags, and adds up folders if wanted, for a complete listing.
    func read(_ items: [FileItem]) {
        readTags(items.map(\.url))
        if calculatesSizes { addUp(items) }
    }

    /// Refresh: what is deeper down may have changed, which no folder's date tells.
    func forgetSizes() {
        stopSizing()
        Task { await Self.sizeCache.removeAll() }
    }

    func decorate(_ items: [FileItem], by sort: FileSortDescriptor) -> [FileItem] {
        guard !tags.isEmpty || (calculatesSizes && !sizes.isEmpty) else { return items }
        let decorated = items.map { item in
            var item = item
            if calculatesSizes, item.size == nil { item.size = sizes[item.url] }
            item.tags = tags[item.url] ?? []
            return item
        }
        return sort.key == .size || sort.key == .tags ? decorated.sorted(by: sort) : decorated
    }

    /// The badge as last found; asks for it if it has not been since the folder was listed.
    func badge(for item: FileItem) -> ProjectBadge? {
        guard item.isDirectory, !item.isSymlink else { return nil }
        let url = item.url
        if asked.insert(url).inserted {
            Task {
                let badge = await Self.badgeCache.badge(for: url)
                guard badges[url] != badge else { return }
                badges[url] = badge
                onBadge?(url)
            }
        }
        return badges[url]
    }

    private func readTags(_ urls: [URL]) {
        tagTask?.cancel()
        tagTask = Task {
            let found = await TagStore.tags(of: urls)
            guard !Task.isCancelled, found != tags else { return }
            tags = found
            onChange?()
        }
    }

    private func addUp(_ items: [FileItem]) {
        // A link's sum would be of the link alone.
        let folders = items.filter { ($0.isDirectory || $0.isPackage) && !$0.isSymlink }
        let wanted = folders.map { "\($0.url.path) \($0.dateModified?.timeIntervalSince1970 ?? 0)" }.sorted()
        guard wanted != summed else { return }
        stopSizing()
        summed = wanted
        sizeTask = Task {
            var published = ContinuousClock.now
            var isNews = false
            for folder in folders {
                let size = try? await Self.sizeCache.size(of: folder.url)
                guard !Task.isCancelled else { return }
                guard let size, sizes[folder.url] != size else { continue }
                sizes[folder.url] = size
                isNews = true
                // Not after each of hundreds of small ones.
                if published.duration(to: .now) > .milliseconds(250) {
                    published = .now
                    isNews = false
                    onChange?()
                }
            }
            if isNews { onChange?() }
        }
    }

    private func stopSizing() {
        sizeTask?.cancel()
        sizeTask = nil
        summed = []
    }
}
