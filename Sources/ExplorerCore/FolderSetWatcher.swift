import Foundation

/// Watches a set of folders that changes over time, saying when anything is in one of them.
@MainActor public final class FolderSetWatcher {
    public var onChange: (() -> Void)?
    /// By lexical path. The ID tells a watcher from an earlier one on the same folder.
    private var watchers: [String: (id: Int, watcher: FolderWatcher)] = [:]
    private var lastID = 0

    public init() {}

    /// Watches `folders` and no others. True if some were not watched before, returning only once
    /// they are: what happened to them in the meantime is for the caller to read again.
    public func watch(_ folders: [URL]) async -> Bool {
        let wanted = Dictionary(folders.map { ($0.lexicalPath, $0) }) { first, _ in first }
        for (path, entry) in watchers where wanted[path] == nil {
            entry.watcher.stop()
            watchers[path] = nil
        }
        var added: [FolderWatcher] = []
        for (path, folder) in wanted where watchers[path] == nil {
            lastID += 1
            let id = lastID
            let watcher = FolderWatcher(folder: folder) { [weak self] event in
                Task { @MainActor in self?.changed(path, id: id, event) }
            }
            watcher.start()
            watchers[path] = (id, watcher)
            added.append(watcher)
        }
        for watcher in added { await watcher.started() }
        return !added.isEmpty
    }

    public func stop() {
        watchers.values.forEach { $0.watcher.stop() }
        watchers = [:]
    }

    private func changed(_ path: String, id: Int, _ event: FolderWatcher.Event) {
        // A watcher that has been stopped may still have had an event on the way.
        guard watchers[path]?.id == id else { return }
        // It may not be watching anything any more, so the next `watch` starts afresh.
        if event == .folderGone {
            watchers[path]?.watcher.stop()
            watchers[path] = nil
        }
        onChange?()
    }
}
