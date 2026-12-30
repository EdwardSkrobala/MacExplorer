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

    public init(url: URL, title: String, symbol: String, kind: Kind) {
        self.url = url
        self.title = title
        self.symbol = symbol
        self.kind = kind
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

    /// Moves the folder at index `from` of `pinned` so that it ends up at index `to`, or at the
    /// end if `to` is past it.
    public mutating func movePinned(from: Int, to: Int) {
        guard pinned.indices.contains(from) else { return }
        let url = pinned.remove(at: from)
        pinned.insert(url, at: min(max(to, 0), pinned.count))
    }

    /// Favorites (the default ones and the pinned, those that exist), "iCloud" if iCloud Drive is
    /// set up, and "Locations" with the mounted volumes, the startup volume first.
    /// Touches the filesystem: never call on the main thread.
    public func sections(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SidebarSection] {
        let defaults = Self.defaultFavorites(home: home)
        let defaultPaths = Set(defaults.map(\.url.lexicalPath))
        var favorites = defaults.filter { Self.isFolder($0.url) }
        favorites += pinned
            .filter { !defaultPaths.contains($0.lexicalPath) && Self.isFolder($0) }
            .map { url in
                SidebarItem(
                    url: url,
                    // As the file table names it: localized, ":" shown as "/".
                    title: FileManager.default.displayName(atPath: url.lexicalPath)
                        .replacingOccurrences(of: ":", with: "/"),
                    symbol: "folder", kind: .pinned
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

    /// Bookmarks, which follow a folder that is renamed or moved. A folder that is missing has
    /// none and is left out. Touches the filesystem: never call on the main thread.
    public static func encodePinned(_ urls: [URL]) -> Data {
        let bookmarks = urls.compactMap { try? $0.bookmarkData() }
        // An array of data always encodes.
        return (try? PropertyListEncoder().encode(bookmarks)) ?? Data()
    }

    /// Bookmarks that no longer resolve are dropped. Nothing is mounted to resolve one.
    /// Touches the filesystem: never call on the main thread.
    public static func decodePinned(_ data: Data) -> [URL] {
        let bookmarks = (try? PropertyListDecoder().decode([Data].self, from: data)) ?? []
        return bookmarks.compactMap { bookmark in
            var isStale = false
            return try? URL(
                resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                relativeTo: nil, bookmarkDataIsStale: &isStale
            )
        }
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
            .volumeLocalizedNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey,
        ]
        let mounted = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes
        ) ?? []
        let startup = URL(filePath: "/", directoryHint: .isDirectory)
        let others = mounted.filter { $0.lexicalPath != "/" }
        return ([startup] + others).map { url in
            let values = try? url.resourceValues(forKeys: keys)
            let isStartup = url.lexicalPath == "/"
            let symbol = isStartup ? "internaldrive" : values?.volumeIsLocal == false ? "network" : "externaldrive"
            let ejectable = !isStartup
                && (values?.volumeIsEjectable == true || values?.volumeIsRemovable == true)
            return SidebarItem(
                url: url, title: values?.volumeLocalizedName ?? url.lastPathComponent,
                symbol: symbol, kind: .volume(ejectable: ejectable)
            )
        }
    }
}
