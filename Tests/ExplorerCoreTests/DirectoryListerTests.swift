import Foundation
import Testing
@testable import ExplorerCore

extension Tag {
    @Tag static var slow: Self
}

private func items(in folder: URL, showHidden: Bool = false) throws -> [String: FileItem] {
    let list = try DirectoryLister.list(folder, showHidden: showHidden)
    return Dictionary(uniqueKeysWithValues: list.map { ($0.url.lastPathComponent, $0) })
}

@Suite struct DirectoryListerTests {
    @Test func listsFilesAndFolders() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("A")
        try tmp.file("b.txt", bytes: 10)

        let found = try items(in: tmp.url)

        #expect(found.count == 2)
        let folder = try #require(found["A"])
        let file = try #require(found["b.txt"])
        #expect(folder.isDirectory)
        #expect(folder.size == nil)
        #expect(folder.kind == "Folder")
        #expect(!file.isDirectory)
        #expect(file.size == 10)
        #expect(file.dateModified != nil)
        #expect(file.dateCreated != nil)
        #expect(!file.kind.isEmpty)
    }

    @Test func dateAddedFilledInDetailedPass() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("A")
        try tmp.file("b.txt")

        for item in try DirectoryLister.list(tmp.url, showHidden: false) {
            #expect(item.dateAdded != nil, "\(item.name)")
        }
        for item in try DirectoryLister.listNames(tmp.url, showHidden: false) {
            #expect(item.dateAdded == nil, "\(item.name)")
        }
    }

    @Test func cancelledTaskStopsListing() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.file("a.txt")
        let folder = tmp.url

        let listing = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try DirectoryLister.list(folder, showHidden: false)
        }

        await #expect(throws: ListingError.cancelled) { try await listing.value }
    }

    /// Both passes must agree, since either one may be what the table shows.
    @Test func onlyOrdinaryFilesShareAnIconByExtension() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.file("plain.txt")
        try tmp.file("tool")
        try tmp.file("custom.txt")
        try tmp.dir("Folder")
        let bookmark = try tmp.url.appending(path: "plain.txt")
            .bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(bookmark, to: tmp.url.appending(path: "alias.txt"))
        // The custom-icon bit (0x0400) of the Finder flags, 8 bytes into the Finder info.
        var finderInfo = [UInt8](repeating: 0, count: 32)
        finderInfo[8] = 0x04
        let custom = tmp.url.appending(path: "custom.txt").path(percentEncoded: false)
        try #require(setxattr(custom, "com.apple.FinderInfo", &finderInfo, finderInfo.count, 0, 0) == 0)

        for list in [DirectoryLister.list, DirectoryLister.listNames] {
            let found = Dictionary(
                uniqueKeysWithValues: try list(tmp.url, false).map { ($0.url.lastPathComponent, $0) }
            )
            #expect(found["plain.txt"]?.sharedIconExtension == "txt")
            #expect(found["plain.txt"]?.hasOwnIcon == false)
            #expect(found["alias.txt"]?.hasOwnIcon == true)
            #expect(found["custom.txt"]?.hasOwnIcon == true)
            for name in ["alias.txt", "custom.txt", "tool", "Folder"] {
                let item = try #require(found[name])
                #expect(item.sharedIconExtension == nil, "\(name)")
            }
        }
    }

    @Test func hidesDotFilesUnlessShowHidden() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.file(".secret")

        #expect(try items(in: tmp.url, showHidden: false).isEmpty)
        let secret = try #require(try items(in: tmp.url, showHidden: true)[".secret"])
        #expect(secret.isHidden)
    }

    @Test func packageIsNotDirectory() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("Foo.app")

        let app = try #require(try items(in: tmp.url)["Foo.app"])

        #expect(app.isPackage)
        #expect(!app.isDirectory)
    }

    @Test func symlinkToFolderIsDirectory() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("target")
        try tmp.symlink("link", to: "target")

        let link = try #require(try items(in: tmp.url)["link"])

        #expect(link.isSymlink)
        #expect(link.isDirectory)
        #expect(!link.isBrokenSymlink)
        #expect(link.size == nil)
        #expect(link.kind == "Folder")
    }

    @Test func listingThroughSymlinkKeepsLinkPath() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let target = try tmp.dir("target")
        try Data().write(to: target.appending(path: "inside.txt"))
        let link = try tmp.symlink("link", to: "target")

        let inside = try #require(try items(in: link)["inside.txt"])

        #expect(inside.url.deletingLastPathComponent().lastPathComponent == "link")
    }

    @Test func brokenSymlinkListed() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.symlink("dangling", to: "nowhere")

        let link = try #require(try items(in: tmp.url)["dangling"])

        #expect(link.isSymlink)
        #expect(link.isBrokenSymlink)
        #expect(!link.isDirectory)
    }

    @Test func missingFolderThrowsNotFound() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let missing = tmp.url.appending(path: "missing", directoryHint: .isDirectory)

        #expect(throws: ListingError.notFound(missing)) {
            try DirectoryLister.list(missing, showHidden: false)
        }
    }

    @Test func fileThrowsNotADirectory() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("plain.txt")

        #expect(throws: ListingError.notADirectory(file)) {
            try DirectoryLister.list(file, showHidden: false)
        }
    }

    @Test func unreadableFolderThrowsAccessDenied() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let locked = try tmp.dir("Locked")
        let path = locked.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }

        #expect(throws: ListingError.accessDenied(locked)) {
            try DirectoryLister.list(locked, showHidden: false)
        }
    }

    @Test func oddNamesRoundTrip() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let names = ["e\u{301}cole", "🙂.txt", ".x", String(repeating: "a", count: 255)]
        for name in names { try tmp.file(name) }

        let listed = try DirectoryLister.list(tmp.url, showHidden: true).map(\.name)

        #expect(listed.count == names.count)
        // String == ignores normalisation, so compare scalars to prove NFD survives.
        let listedScalars = Set(listed.map { Array($0.unicodeScalars) })
        for name in names { #expect(listedScalars.contains(Array(name.unicodeScalars))) }
    }

    @Test func entriesThatVanishMidListingAreLeftOut() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let kept = try tmp.file("kept")
        let gone = tmp.url.appending(path: "gone")
        for keys in [DirectoryLister.nameKeys, [.isDirectoryKey, .localizedTypeDescriptionKey]] {
            let items = try DirectoryLister.items(for: [kept, gone], in: tmp.url, keys: keys)
            #expect(items.map(\.name) == ["kept"])
        }
    }

    @Test func aFolderThatVanishesMidListingIsNotFoundRatherThanEmpty() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = tmp.url.appending(path: "gone", directoryHint: .isDirectory)
        #expect(throws: ListingError.notFound(folder)) {
            try DirectoryLister.items(for: [folder.appending(path: "a")], in: folder, keys: DirectoryLister.nameKeys)
        }
    }

    @Test func listNamesMatchesListWithoutMetadata() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("A")
        try tmp.dir("Foo.app")
        try tmp.file("b.txt", bytes: 10)
        try tmp.file(".secret")
        try tmp.symlink("link", to: "A")
        try tmp.symlink("dangling", to: "nowhere")

        for showHidden in [false, true] {
            let full = try DirectoryLister.list(tmp.url, showHidden: showHidden)
            let names = try DirectoryLister.listNames(tmp.url, showHidden: showHidden)
            let byURL = Dictionary(uniqueKeysWithValues: full.map { ($0.url, $0) })

            #expect(Set(names.map(\.url)) == Set(byURL.keys))
            for item in names {
                let other = try #require(byURL[item.url])
                #expect(item.name == other.name)
                #expect(item.isDirectory == other.isDirectory)
                #expect(item.isPackage == other.isPackage)
                #expect(item.isHidden == other.isHidden)
                #expect(item.isSymlink == other.isSymlink)
                #expect(item.isBrokenSymlink == other.isBrokenSymlink)
                #expect(item.size == nil)
                #expect(item.dateModified == nil)
                #expect(item.dateCreated == nil)
                #expect(item.dateAdded == nil)
                #expect(item.kind == (item.isDirectory ? "Folder" : ""))
            }
        }
    }

    /// The names pass reads the directory itself; Foundation's listing of the same keys is the
    /// reference for what it must produce.
    @Test func listNamesMatchesFoundation() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("folder")
        try tmp.dir("dotted.folder")
        try tmp.dir(".hiddenFolder")
        try tmp.dir("Foo.app")
        try tmp.file("plain.txt", bytes: 3)
        try tmp.file("noextension")
        try tmp.file(".dotfile")
        for name in ["e\u{301}cole", "🙂 emoji.txt", "a:b", String(repeating: "a", count: 255)] {
            try tmp.file(name)
        }
        for name in ["flagged.txt", "flaggedFolder"] {
            let url = name.hasSuffix(".txt") ? try tmp.file(name) : try tmp.dir(name)
            #expect(chflags(url.path(percentEncoded: false), UInt32(UF_HIDDEN)) == 0)
        }
        var hiddenExtension = try tmp.file("extensionless.txt")
        var values = URLResourceValues()
        values.hasHiddenExtension = true
        try hiddenExtension.setResourceValues(values)
        try tmp.symlink("link-to-folder", to: "folder")
        try tmp.symlink("link-to-file", to: "plain.txt")
        try tmp.symlink("broken", to: "nowhere")
        let link = try tmp.symlink("listed-through", to: ".")
        let sort = FileSortDescriptor.default

        for folder in [tmp.url, link] {
            for showHidden in [false, true] {
                let expected = try DirectoryLister.list(folder, showHidden: showHidden, keys: DirectoryLister.nameKeys)
                // Not through `listNames`, which would hide a failure behind its fallback.
                let found = try #require(DirectoryLister.bulkNames(folder, showHidden: showHidden))

                #expect(found.count == expected.count)
                #expect(Set(found) == Set(expected))
                #expect(found.sorted(by: sort).map(\.url) == expected.sorted(by: sort).map(\.url))
                #expect(found.contains { $0.name == "flagged.txt" } == showHidden)
            }
        }
    }

    @Test func listNamesThrowsForFileAndUnreadableFolder() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("plain.txt")
        let locked = try tmp.dir("Locked")
        let path = locked.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }

        #expect(throws: ListingError.notADirectory(file)) {
            try DirectoryLister.listNames(file, showHidden: false)
        }
        #expect(throws: ListingError.accessDenied(locked)) {
            try DirectoryLister.listNames(locked, showHidden: false)
        }
    }

    @Test func listNamesThrowsLikeList() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let missing = tmp.url.appending(path: "missing", directoryHint: .isDirectory)

        #expect(throws: ListingError.notFound(missing)) {
            try DirectoryLister.listNames(missing, showHidden: false)
        }
    }

    @Test func colonOnDiskIsDisplayedAsSlash() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.file("a:b")

        #expect(try DirectoryLister.list(tmp.url, showHidden: false).map(\.name) == ["a/b"])
    }

    @Test func namesMatchFinderDisplayNames() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        var hidden = try tmp.file("hidden.txt")
        var values = URLResourceValues()
        values.hasHiddenExtension = true
        try hidden.setResourceValues(values)
        try tmp.file("shown.txt")
        try tmp.dir("Foo.app")
        try tmp.symlink("link.txt", to: "shown.txt")

        for item in try DirectoryLister.list(tmp.url, showHidden: false) {
            let expected = FileManager.default.displayName(atPath: item.url.path(percentEncoded: false))
            #expect(item.name == expected)
        }
        // Finder's "Show all filename extensions" overrides the per-file flag.
        let showsAll = UserDefaults.standard.bool(forKey: "AppleShowAllExtensions")
        #expect(try items(in: tmp.url)["hidden.txt"]?.name == (showsAll ? "hidden.txt" : "hidden"))
    }
}

/// Timing tests, serialized so they don't compete with each other for the disk.
@Suite(.serialized, .tags(.slow)) struct DirectoryListerPerformanceTests {
    @Test func tenThousandEntriesUnder500ms() throws {
        try expectFastListing { tmp, i in try tmp.file("file\(i)") }
    }

    @Test func tenThousandDirectoriesUnder500ms() throws {
        try expectFastListing { tmp, i in try tmp.dir("dir\(i)") }
    }

    /// First paint has 150 ms for 10 000 entries, so the names-only pass must leave room to draw.
    @Test func tenThousandNamesUnder150ms() throws {
        try expectFastListing(under: .milliseconds(150), DirectoryLister.listNames) { tmp, i in try tmp.file("file\(i)") }
    }

    @Test func tenThousandDirectoryNamesUnder150ms() throws {
        try expectFastListing(under: .milliseconds(150), DirectoryLister.listNames) { tmp, i in try tmp.dir("dir\(i)") }
    }

    private func expectFastListing(
        under budget: Duration = .milliseconds(500),
        _ list: (URL, Bool) throws(ListingError) -> [FileItem] = DirectoryLister.list,
        _ make: (TempDir, Int) throws -> Void
    ) throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        for i in 0..<10_000 { try make(tmp, i) }

        var count = 0
        let elapsed = try ContinuousClock().measure {
            count = try list(tmp.url, false).count
        }

        #expect(count == 10_000)
        print("listed 10000 in \(elapsed)")
        #expect(elapsed < budget, "listing took \(elapsed)")
    }
}
