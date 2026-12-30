import Foundation

/// One row of the sidebar.
public struct SidebarItem: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable { case favorite, pinned, iCloud, volume(ejectable: Bool) }

    public var id: URL { url }
    public let url: URL
    public let title: String
    /// SF Symbol name.
    public let symbol: String
    public let kind: Kind
    /// False for a pinned folder that is not there now.
    public let isAvailable: Bool

    public init(url: URL, title: String, symbol: String, kind: Kind, isAvailable: Bool = true) {
        self.url = url
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.isAvailable = isAvailable
    }
}

public struct SidebarSection: Sendable, Equatable {
    public let title: String
    public let items: [SidebarItem]

    public init(title: String, items: [SidebarItem]) {
        self.title = title
        self.items = items
    }
}

/// What the sidebar shows. Only the pinned folders are state; the rest is read by `sections`.
public struct SidebarModel: Sendable, Equatable {
    /// In the user's order. A folder that is missing stays here, so that it can come back.
    public private(set) var pinned: [URL] = []

    public init(pinned: [URL] = []) {
        pinned.forEach { pin($0) }
    }

    /// Appends `url`, unless it is pinned already or is a default favorite.
    /// Lexical, so safe on the main thread.
    public mutating func pin(_ url: URL) {
        let path = url.lexicalPath
        let defaults = Self.defaultFavorites(home: FileManager.default.homeDirectoryForCurrentUser)
        guard !pinned.contains(where: { $0.lexicalPath == path }),
              !defaults.contains(where: { $0.url.lexicalPath == path })
        else { return }
        pinned.append(url)
    }

    public mutating func unpin(_ url: URL) {
        let path = url.lexicalPath
        pinned.removeAll { $0.lexicalPath == path }
    }

    /// Moves a pinned folder in front of `before`, or to the end if that is nil or not pinned.
    public mutating func movePinned(_ url: URL, before: URL?) {
        let path = url.lexicalPath
        let target = before?.lexicalPath
        guard target != path, let from = pinned.firstIndex(where: { $0.lexicalPath == path }) else { return }
        let moved = pinned.remove(at: from)
        let to = target.flatMap { target in pinned.firstIndex { $0.lexicalPath == target } }
        pinned.insert(moved, at: to ?? pinned.count)
    }

    /// Favorites (the default ones that exist, then every pinned folder), "iCloud" if iCloud Drive is
    /// set up, and "Locations" with the mounted volumes, the startup volume first.
    /// Touches the filesystem: never call on the main thread.
    public func sections(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SidebarSection] {
        let defaults = Self.defaultFavorites(home: home)
        let defaultPaths = Set(defaults.map(\.url.lexicalPath))
        var favorites = defaults.filter { Self.isFolder($0.url) }
        favorites += pinned
            .filter { !defaultPaths.contains($0.lexicalPath) }
            .map { url in
                SidebarItem(
                    url: url,
                    // As the file table names it: localized, ":" shown as "/".
                    title: FileManager.default.displayName(atPath: url.lexicalPath)
                        .replacingOccurrences(of: ":", with: "/"),
                    symbol: "folder", kind: .pinned, isAvailable: Self.isFolder(url)
                )
            }
        var sections = [SidebarSection(title: "Favorites", items: favorites)]

        let drive = home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        if Self.isFolder(drive) {
            let item = SidebarItem(url: drive, title: "iCloud Drive", symbol: "icloud", kind: .iCloud)
            sections.append(SidebarSection(title: "iCloud", items: [item]))
        }

        sections.append(SidebarSection(title: "Locations", items: Self.volumes()))
        return sections
    }

    /// For each pinned folder, the nearest folder above it that there is: a change in one of these
    /// is what can make a pin come or go. Touches the filesystem: never call on the main thread.
    public func foldersToWatch() -> [URL] {
        var folders: [String: URL] = [:]
        for url in pinned {
            var above = NavigationHistory.parent(of: url)
            while let folder = above, !Self.isFolder(folder) { above = NavigationHistory.parent(of: folder) }
            if let above { folders[above.lexicalPath] = above }
        }
        return folders.sorted { $0.key < $1.key }.map(\.value)
    }

    /// What is saved of a pinned folder: the bookmark follows it when it is renamed or moved, and
    /// the path is what remains while the bookmark cannot be made or resolved.
    private struct PinnedEntry: Codable {
        var bookmark: Data?
        var path: String
    }

    /// Every folder is kept. One that cannot be bookmarked now, being away, keeps the bookmark it
    /// has in `bookmarks`, which are keyed by lexical path; the ones written are returned.
    /// Touches the filesystem: never call on the main thread.
    public static func encodePinned(
        _ urls: [URL], bookmarks: [String: Data] = [:]
    ) -> (data: Data, bookmarks: [String: Data]) {
        var written: [String: Data] = [:]
        let entries = urls.map { url in
            let path = url.lexicalPath
            let bookmark = (try? url.bookmarkData()) ?? bookmarks[path]
            written[path] = bookmark
            return PinnedEntry(bookmark: bookmark, path: path)
        }
        // An array of strings and data always encodes.
        return ((try? PropertyListEncoder().encode(entries)) ?? Data(), written)
    }

    /// A folder whose bookmark does not resolve, or leads into a Trash, keeps its saved path, so
    /// that it can come back. `bookmarks` are the saved ones, to be passed back to `encodePinned`.
    /// `needsResave` if a bookmark is stale or its folder has moved.
    /// Nothing is mounted to resolve one. Touches the filesystem: never call on the main thread.
    public static func decodePinned(_ data: Data) -> (urls: [URL], bookmarks: [String: Data], needsResave: Bool) {
        let entries = (try? PropertyListDecoder().decode([PinnedEntry].self, from: data)) ?? []
        var bookmarks: [String: Data] = [:]
        var needsResave = false
        let urls = entries.map { entry in
            let saved = URL(filePath: entry.path, directoryHint: .isDirectory)
            var url = saved
            var isStale = false
            if let bookmark = entry.bookmark,
               let resolved = try? URL(
                   resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                   relativeTo: nil, bookmarkDataIsStale: &isStale
               ),
               !isInTrash(resolved) {
                if isStale || resolved.lexicalPath != saved.lexicalPath { needsResave = true }
                url = resolved
            }
            bookmarks[url.lexicalPath] = entry.bookmark
            return url
        }
        return (urls, bookmarks, needsResave)
    }

    private static func isInTrash(_ url: URL) -> Bool {
        let path = url.lexicalPath
        return path.contains("/.Trash/") || path.contains("/.Trashes/")
    }

    /// Whether or not they exist.
    private static func defaultFavorites(home: URL) -> [SidebarItem] {
        func favorite(_ title: String, _ url: URL, _ symbol: String) -> SidebarItem {
            SidebarItem(url: url, title: title, symbol: symbol, kind: .favorite)
        }
        func inHome(_ name: String) -> URL { home.appending(path: name, directoryHint: .isDirectory) }
        return [
            favorite("Desktop", inHome("Desktop"), "menubar.dock.rectangle"),
            favorite("Documents", inHome("Documents"), "doc"),
            favorite("Downloads", inHome("Downloads"), "arrow.down.circle"),
            favorite("Home", home, "house"),
            favorite("Applications", URL(filePath: "/Applications", directoryHint: .isDirectory), "square.grid.3x3"),
        ]
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.lexicalPath, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    private static func volumes() -> [SidebarItem] {
        let keys: Set<URLResourceKey> = [
            .volumeLocalizedNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
            .volumeIsInternalKey, .volumeIsLocalKey,
        ]
        let mounted = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes
        ) ?? []
        let startup = URL(filePath: "/", directoryHint: .isDirectory)
        let others = mounted.filter { $0.lexicalPath != "/" }
        return ([startup] + others).compactMap { url in
            let values = try? url.resourceValues(forKeys: keys)
            let isStartup = url.lexicalPath == "/"
            // A volume that cannot be read cannot be shown; the startup volume always is.
            guard values != nil || isStartup else { return nil }
            let kind = classify(
                isStartup: isStartup, isEjectable: values?.volumeIsEjectable,
                isRemovable: values?.volumeIsRemovable, isInternal: values?.volumeIsInternal,
                isLocal: values?.volumeIsLocal
            )
            return SidebarItem(
                url: url, title: values?.volumeLocalizedName ?? url.lastPathComponent,
                symbol: kind.symbol, kind: .volume(ejectable: kind.ejectable)
            )
        }
    }

    /// The symbol and ejectability of a volume; nil stands for a value that is not known.
    static func classify(
        isStartup: Bool, isEjectable: Bool?, isRemovable: Bool?, isInternal: Bool?, isLocal: Bool?
    ) -> (symbol: String, ejectable: Bool) {
        if isStartup { return ("internaldrive", false) }
        let symbol = isLocal == false ? "network" : isInternal == true ? "internaldrive" : "externaldrive"
        let ejectable = isEjectable == true || isRemovable == true || isInternal == false || isLocal == false
        return (symbol, ejectable)
    }
}
