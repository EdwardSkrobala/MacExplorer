import Foundation
import Testing
import ExplorerCore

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
        var model = SidebarModel(pinned: [folder("/x/a"), folder("/x/b"), folder("/x/c")])

        model.movePinned(from: 0, to: 2)
        #expect(model.pinned.map(\.lastPathComponent) == ["b", "c", "a"])

        model.movePinned(from: 2, to: 0)
        #expect(model.pinned.map(\.lastPathComponent) == ["a", "b", "c"])

        model.movePinned(from: 5, to: 0)
        model.movePinned(from: 0, to: 9)
        #expect(model.pinned.map(\.lastPathComponent) == ["b", "c", "a"])
    }

    @Test func missingPinnedOmitted() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let pinned = try tmp.dir("pinned")
        let model = SidebarModel(pinned: [pinned])
        try FileManager.default.removeItem(at: pinned)

        #expect(!section("Favorites", model, home: tmp.url).contains { $0.kind == .pinned })
        #expect(model.pinned == [pinned])
    }

    @Test func bookmarkRoundTrip() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let urls = [try tmp.dir("b"), try tmp.dir("a")]

        let decoded = SidebarModel.decodePinned(SidebarModel.encodePinned(urls))

        #expect(paths(decoded) == paths(urls))
    }

    @Test func unresolvableBookmarkDropped() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let kept = try tmp.dir("kept")
        let gone = try tmp.dir("gone")
        let data = SidebarModel.encodePinned([gone, kept])
        try FileManager.default.removeItem(at: gone)

        #expect(paths(SidebarModel.decodePinned(data)) == paths([kept]))
        #expect(SidebarModel.decodePinned(Data("junk".utf8)) == [])
    }

    @Test func locationsStartWithStartupVolume() throws {
        let startup = try #require(section("Locations", SidebarModel(), home: .homeDirectory).first)

        #expect(startup.url.lexicalPath == "/")
        #expect(startup.symbol == "internaldrive")
        #expect(startup.kind == .volume(ejectable: false))
        #expect(!startup.title.isEmpty)
    }
}
