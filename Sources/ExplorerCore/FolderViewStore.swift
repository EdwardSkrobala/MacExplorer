import Foundation
import Synchronization

/// Which columns a folder shows, in what order and how wide. Column ids are the app's.
public struct FolderColumns: Codable, Equatable, Sendable {
    public var order: [String]
    public var widths: [String: Double]
    public var hidden: Set<String>

    public init(order: [String], widths: [String: Double], hidden: Set<String>) {
        self.order = order
        self.widths = widths
        self.hidden = hidden
    }
}

/// How one folder is shown. `sort` includes folders-on-top.
public struct FolderView: Codable, Equatable, Sendable {
    public var sort: FileSortDescriptor
    public var columns: FolderColumns

    public init(sort: FileSortDescriptor, columns: FolderColumns) {
        self.sort = sort
        self.columns = columns
    }
}

/// The folders whose view has been adjusted, the 2,000 used last; others use the default view.
///
/// The first call of any method reads the file, and `save` writes it: make both off the main thread.
public final class FolderViewStore: Sendable {
    public static let limit = 2000
    private static let version = 1

    public static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "MacExplorer/FolderViews.json", directoryHint: .notDirectory)
    }

    private struct Entry: Codable {
        var path: String
        var view: FolderView
    }

    private struct Stored: Codable {
        var version: Int
        /// Least recently used first.
        var folders: [Entry]
    }

    private struct State {
        var views: LRU<String, FolderView>?
        var isDirty = false
    }

    private let file: URL
    private let state = Mutex(State())

    public init(file: URL = FolderViewStore.defaultFile) {
        self.file = file
    }

    /// Nil: the folder uses the default view.
    public func view(for folder: URL) -> FolderView? {
        withViews { views, _ in views.value(for: folder.lexicalPath) }
    }

    public func setView(_ view: FolderView, for folder: URL) {
        withViews { views, isDirty in
            views.set(view, for: folder.lexicalPath)
            isDirty = true
        }
    }

    /// Reset This Folder's View.
    public func reset(_ folder: URL) {
        withViews { views, isDirty in
            views.remove(folder.lexicalPath)
            isDirty = true
        }
    }

    /// Apply This View to All Folders, once the view has been made the default.
    public func resetAll() {
        withViews { views, isDirty in
            views.removeAll()
            isDirty = true
        }
    }

    /// Writes what has changed, if anything.
    public func save() throws {
        // Held while writing, so that an older state never lands on a newer one.
        try state.withLock { state in
            guard state.isDirty, let views = state.views else { return }
            let folders = views.keys.compactMap { path in views.peek(path).map { Entry(path: path, view: $0) } }
            let data = try JSONEncoder().encode(Stored(version: Self.version, folders: folders))
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: file, options: .atomic)
            state.isDirty = false
        }
    }

    private func withViews<T: Sendable>(_ body: (inout LRU<String, FolderView>, inout Bool) -> T) -> T {
        state.withLock { state in
            var views = state.views ?? load()
            defer { state.views = views }
            return body(&views, &state.isDirty)
        }
    }

    /// A file that is missing, corrupt or of another version counts as empty.
    private func load() -> LRU<String, FolderView> {
        var views = LRU<String, FolderView>(limit: Self.limit)
        if let data = try? Data(contentsOf: file),
           let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.version == Self.version {
            for entry in stored.folders.suffix(Self.limit) { views.set(entry.view, for: entry.path) }
        }
        return views
    }
}
