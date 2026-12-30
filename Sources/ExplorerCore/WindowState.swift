import Foundation

/// Where one window was, as kept across launches. Paths are absolute.
public struct WindowState: Codable, Equatable, Sendable {
    /// The row at the top of the list, and how far down it the visible area starts.
    public struct Scroll: Codable, Equatable, Sendable {
        public var path: String
        public var offset: Double

        public init(path: String, offset: Double) {
            self.path = path
            self.offset = offset
        }
    }

    /// What became of the saved folder.
    public enum Resolution: Equatable, Sendable {
        case saved
        /// It has been renamed or moved, and the bookmark has followed it.
        case moved(URL)
        /// It has gone: its nearest existing parent, or else home.
        case fallback(URL)

        /// The folder to start in.
        public func folder(saved: URL) -> URL {
            switch self {
            case .saved: saved
            case .moved(let url), .fallback(let url): url
            }
        }
    }

    /// Of Back and of Forward.
    private static let historyLimit = 50
    private static let version = 1
    /// Of selected items. A larger selection would be slow to save and to read at launch.
    public static let selectionLimit = 500

    public var path: String
    /// Follows the current folder when it is renamed or moved; `path` is what remains otherwise.
    public var bookmark: Data?
    /// The next folder to go back to is last, as is the next to go forward to.
    public var back: [String]
    public var forward: [String]
    public var recent: [String]
    public var selection: [String]
    public var scroll: Scroll?

    public init(
        path: String, bookmark: Data?, back: [String], forward: [String], recent: [String],
        selection: [String], scroll: Scroll?
    ) {
        self.path = path
        self.bookmark = bookmark
        self.back = back
        self.forward = forward
        self.recent = recent
        self.selection = selection
        self.scroll = scroll
    }

    /// The paths to keep of a selection: all of them, or of too many only the first, the anchor.
    public static func selectionToStore<Selected: Collection>(
        _ selected: Selected, path: (Selected.Element) -> String
    ) -> [String] {
        selected.count > selectionLimit ? selected.prefix(1).map(path) : selected.map(path)
    }

    public init(history: NavigationHistory, bookmark: Data?, selection: [String], scroll: Scroll?) {
        self.init(
            path: history.current.lexicalPath, bookmark: bookmark,
            back: history.backStack.suffix(Self.historyLimit).map(\.lexicalPath),
            forward: history.forwardStack.suffix(Self.historyLimit).map(\.lexicalPath),
            recent: history.recent.map(\.lexicalPath), selection: selection, scroll: scroll
        )
    }

    /// Folders that have gone are kept; going to one says so. Nothing is read from disk.
    public var history: NavigationHistory {
        func folders(_ paths: [String]) -> [URL] {
            paths.filter { $0.hasPrefix("/") }.map { URL(filePath: $0, directoryHint: .isDirectory) }
        }
        return NavigationHistory(
            current: URL(filePath: path, directoryHint: .isDirectory),
            back: Array(folders(back).suffix(Self.historyLimit)),
            forward: Array(folders(forward).suffix(Self.historyLimit)),
            recent: folders(recent)
        )
    }

    /// Rewrites every path that was in `old`, which has moved to `new`.
    public mutating func relocate(from old: URL, to new: URL) {
        func moved(_ path: String) -> String {
            URL(filePath: path).relocated(from: old, to: new)?.lexicalPath ?? path
        }
        path = moved(path)
        back = back.map(moved)
        forward = forward.map(moved)
        recent = recent.map(moved)
        selection = selection.map(moved)
        if let top = scroll?.path { scroll?.path = moved(top) }
    }

    // MARK: - Storage

    private struct Stored: Codable {
        var version: Int
        var windows: [WindowState]
    }

    public static func encode(_ windows: [WindowState]) -> Data {
        let encoder = JSONEncoder()
        // So that the same state is the same bytes, and need not be written again.
        encoder.outputFormatting = .sortedKeys
        // Strings, data and finite numbers always encode.
        return (try? encoder.encode(Stored(version: version, windows: windows))) ?? Data()
    }

    /// Nil if the data is corrupt or of another version.
    public static func decode(_ data: Data) -> [WindowState]? {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.version == version
        else { return nil }
        return stored.windows.filter { $0.path.hasPrefix("/") }
    }

    // MARK: - Restoring

    /// Where to start, given the saved folder. Nothing is mounted to resolve the bookmark.
    /// Touches the filesystem: never call on the main thread.
    public static func resolveFolder(
        path: String, bookmark: Data?, home: URL, isFolder: (URL) -> Bool = isDirectory
    ) -> Resolution {
        let saved = URL(filePath: path, directoryHint: .isDirectory)
        var isStale = false
        if let bookmark,
           let resolved = try? URL(
               resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
               relativeTo: nil, bookmarkDataIsStale: &isStale
           ),
           resolved.lexicalPath != saved.lexicalPath, !SidebarModel.isInTrash(resolved), isFolder(resolved) {
            return .moved(resolved)
        }
        if isFolder(saved) { return .saved }
        var above = NavigationHistory.parent(of: saved)
        while let folder = above {
            if isFolder(folder) { return .fallback(folder) }
            above = NavigationHistory.parent(of: folder)
        }
        return .fallback(home)
    }

    public static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.lexicalPath, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}
