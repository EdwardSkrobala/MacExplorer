import Foundation
import Testing
@testable import ExplorerCore

private func paths(_ urls: [URL]) -> [String] {
    urls.map { $0.resolvingSymlinksInPath().lexicalPath }
}

private func section(_ title: String, _ model: SidebarModel, home: URL) -> [SidebarItem] {
    model.sections(home: home).first { $0.title == title }?.items ?? []
}

private func folder(_ path: String) -> URL {
    URL(filePath: path, directoryHint: .isDirectory)
}

@Suite struct SidebarModelTests {
    @Test func favoritesOrder() throws {
        let home = try TempDir()
        defer { home.remove() }
        for name in ["Downloads", "Desktop", "Documents"] { try home.dir(name) }

        let favorites = section("Favorites", SidebarModel(), home: home.url)

        // Applications is the system's, not the home folder's.
        #expect(favorites.map(\.title) == ["Desktop", "Documents", "Downloads", "Home", "Applications"])
        #expect(favorites.map(\.symbol) == [
            "menubar.dock.rectangle", "doc", "arrow.down.circle", "house", "square.grid.3x3",
        ])
        #expect(favorites.allSatisfy { $0.kind == .favorite })

        try FileManager.default.removeItem(at: home.url.appending(path: "Documents"))

        #expect(section("Favorites", SidebarModel(), home: home.url).map(\.title)
            == ["Desktop", "Downloads", "Home", "Applications"])
    }

    @Test func pinnedFollowsFavorites() throws {
        let home = try TempDir()
        defer { home.remove() }
        let projects = try home.dir("Projects")

        let last = try #require(section("Favorites", SidebarModel(pinned: [projects]), home: home.url).last)

        #expect(last.title == "Projects")
        #expect(last.symbol == "folder")
        #expect(last.kind == .pinned)
    }

    @Test func iCloudOnlyIfPresent() throws {
        let home = try TempDir()
        defer { home.remove() }
        #expect(!SidebarModel().sections(home: home.url).contains { $0.title == "iCloud" })

        let drive = home.url.appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)

        #expect(SidebarModel().sections(home: home.url).map(\.title) == ["Favorites", "iCloud", "Locations"])
        let item = try #require(section("iCloud", SidebarModel(), home: home.url).first)
        #expect(item.title == "iCloud Drive")
        #expect(item.symbol == "icloud")
        #expect(item.kind == .iCloud)
    }

    @Test func pinDedupes() {
        var model = SidebarModel()

        model.pin(folder("/x/a"))
        model.pin(folder("/x/b"))
        model.pin(URL(filePath: "/x/b/../a"))

        #expect(model.pinned.map(\.lexicalPath) == ["/x/a", "/x/b"])
    }

    @Test func pinIgnoresDefaultFavorite() {
        var model = SidebarModel()
        let home = FileManager.default.homeDirectoryForCurrentUser

        for url in [home, home.appending(path: "Desktop"), home.appending(path: "Documents"),
                    home.appending(path: "Downloads"), folder("/Applications")] {
            model.pin(url)
        }

        #expect(model.pinned == [])
    }

    @Test func unpinRemoves() {
        var model = SidebarModel(pinned: [folder("/x/a"), folder("/x/b")])

        model.unpin(URL(filePath: "/x/a"))

        #expect(model.pinned.map(\.lexicalPath) == ["/x/b"])
    }

    @Test func movePinned() {
        let a = folder("/x/a"), b = folder("/x/b"), c = folder("/x/c")
        var model = SidebarModel(pinned: [a, b, c])

        model.movePinned(a, before: nil)
        #expect(model.pinned.map(\.lastPathComponent) == ["b", "c", "a"])

        model.movePinned(a, before: b)
        #expect(model.pinned.map(\.lastPathComponent) == ["a", "b", "c"])

        model.movePinned(c, before: URL(filePath: "/x/b"))
        #expect(model.pinned.map(\.lastPathComponent) == ["a", "c", "b"])

        // Not pinned, and onto itself: nothing happens. An unknown target means the end.
        model.movePinned(folder("/x/z"), before: a)
        model.movePinned(c, before: c)
        #expect(model.pinned.map(\.lastPathComponent) == ["a", "c", "b"])
        model.movePinned(a, before: folder("/x/z"))
        #expect(model.pinned.map(\.lastPathComponent) == ["c", "b", "a"])
    }

    @Test func missingPinnedUnavailable() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let pinned = try tmp.dir("pinned")
        let model = SidebarModel(pinned: [pinned])
        #expect(section("Favorites", model, home: tmp.url).filter { $0.kind == .pinned }.map(\.isAvailable) == [true])
        try FileManager.default.removeItem(at: pinned)

        let row = try #require(section("Favorites", model, home: tmp.url).last)

        #expect(row.kind == .pinned)
        #expect(row.title == "pinned")
        #expect(!row.isAvailable)
        #expect(model.pinned == [pinned])
    }

    @Test func bookmarkRoundTrip() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let urls = [try tmp.dir("b"), try tmp.dir("a")]

        let decoded = SidebarModel.decodePinned(SidebarModel.encodePinned(urls).data)

        #expect(paths(decoded.urls) == paths(urls))
    }

    @Test func unresolvableBookmarkKeepsPath() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let kept = try tmp.dir("kept")
        let gone = try tmp.dir("gone")
        let data = SidebarModel.encodePinned([gone, kept]).data
        try FileManager.default.removeItem(at: gone)

        let decoded = SidebarModel.decodePinned(data)

        #expect(decoded.urls.map(\.lastPathComponent) == ["gone", "kept"])
        let model = SidebarModel(pinned: decoded.urls)
        let rows = section("Favorites", model, home: tmp.url).filter { $0.kind == .pinned }
        #expect(rows.map(\.title) == ["gone", "kept"])
        #expect(rows.map(\.isAvailable) == [false, true])
        #expect(SidebarModel.decodePinned(Data("junk".utf8)).urls == [])
    }

    @Test func missingFolderSurvivesSaving() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let later = tmp.url.appending(path: "later", directoryHint: .isDirectory)

        let decoded = SidebarModel.decodePinned(SidebarModel.encodePinned([later]).data)

        #expect(decoded.urls.map(\.lexicalPath) == [later.lexicalPath])
        #expect(!decoded.needsResave)
    }

    @Test func movedFolderIsFollowedAndResaved() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let old = try tmp.dir("old")
        let data = SidebarModel.encodePinned([old]).data
        let new = tmp.url.appending(path: "new", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: old, to: new)

        let decoded = SidebarModel.decodePinned(data)

        #expect(paths(decoded.urls) == paths([new]))
        #expect(decoded.needsResave)
    }

    @Test(arguments: [".Trash", ".Trashes"]) func trashedFolderIsMissing(trash: String) throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let pinned = try tmp.dir("pinned")
        let data = SidebarModel.encodePinned([pinned]).data
        try FileManager.default.moveItem(at: pinned, to: try tmp.dir(trash).appending(path: "pinned"))

        let decoded = SidebarModel.decodePinned(data)

        #expect(decoded.urls.map(\.lexicalPath) == [pinned.lexicalPath])
        #expect(!decoded.needsResave)
    }

    /// Saving while a pin is away must not lose what can find it again.
    @Test func savingKeepsBookmarkOfMissingPin() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let pinned = try tmp.dir("pinned")
        let data = SidebarModel.encodePinned([pinned]).data
        let trashed = try tmp.dir(".Trash").appending(path: "pinned")
        try FileManager.default.moveItem(at: pinned, to: trashed)

        let away = SidebarModel.decodePinned(data)
        let resaved = SidebarModel.encodePinned(away.urls, bookmarks: away.bookmarks).data
        let renamed = tmp.url.appending(path: "renamed", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: trashed, to: renamed)

        #expect(paths(SidebarModel.decodePinned(resaved).urls) == paths([renamed]))
    }

    /// Renamed while the app runs, then saved again, as when another folder is pinned.
    @Test func savingKeepsBookmarkOfPinRenamedSinceTheLastSave() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let pinned = try tmp.dir("pinned")
        let first = SidebarModel.encodePinned([pinned])
        let renamed = tmp.url.appending(path: "renamed", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: pinned, to: renamed)

        let second = SidebarModel.encodePinned([pinned], bookmarks: first.bookmarks)

        #expect(paths(SidebarModel.decodePinned(second.data).urls) == paths([renamed]))
    }

    @Test func volumeClassification() {
        func classify(
            startup: Bool = false, ejectable: Bool? = false, removable: Bool? = false,
            isInternal: Bool? = true, isLocal: Bool? = true
        ) -> (String, Bool) {
            let result = SidebarModel.classify(
                isStartup: startup, isEjectable: ejectable, isRemovable: removable,
                isInternal: isInternal, isLocal: isLocal
            )
            return (result.symbol, result.ejectable)
        }
        // The startup volume is never ejectable.
        #expect(classify(startup: true, ejectable: true, isInternal: false) == ("internaldrive", false))
        #expect(classify() == ("internaldrive", false))
        #expect(classify(isInternal: false) == ("externaldrive", true))
        #expect(classify(ejectable: true, isInternal: nil) == ("externaldrive", true))
        #expect(classify(removable: true) == ("internaldrive", true))
        #expect(classify(isInternal: nil, isLocal: false) == ("network", true))
        #expect(classify(isInternal: nil, isLocal: nil) == ("externaldrive", false))
    }

    @Test func locationsStartWithStartupVolume() throws {
        let startup = try #require(section("Locations", SidebarModel(), home: .homeDirectory).first)

        #expect(startup.url.lexicalPath == "/")
        #expect(startup.symbol == "internaldrive")
        #expect(startup.kind == .volume(ejectable: false))
        #expect(!startup.title.isEmpty)
    }
}
