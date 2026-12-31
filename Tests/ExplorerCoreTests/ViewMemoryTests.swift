import Foundation
import Testing
@testable import ExplorerCore

@Suite struct ProjectBadgeTests {
    @Test func firstMarkerInPriorityOrderWins() {
        #expect(ProjectBadge.detect(names: ["package.json", "main.tf", ".git"]) == .git)
        #expect(ProjectBadge.detect(names: ["package.json", "main.tf"]) == .terraform)
        #expect(ProjectBadge.detect(names: ["A.xcodeproj", "build.gradle.kts"]) == .java)
        #expect(ProjectBadge.detect(names: ["compose.yaml"]) == .docker)
        #expect(ProjectBadge.detect(names: ["A.xcworkspace"]) == .xcode)
        #expect(ProjectBadge.detect(names: ["readme.md"]) == nil)
        #expect(ProjectBadge.git.kindText == "Folder — Git repository")
    }

    @Test func oneLevelDeepAndCachedUntilFolderChanges() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("sub")
        try tmp.file("sub/go.mod")
        let cache = ProjectBadgeCache()
        #expect(await cache.badge(for: tmp.url) == nil)
        try tmp.file("Cargo.toml")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: tmp.url.lexicalPath)
        #expect(await cache.badge(for: tmp.url) == .rust)
    }
}

@Suite struct FolderViewStoreTests {
    private let view = FolderView(
        sort: FileSortDescriptor(key: .size, ascending: false, foldersFirst: false),
        columns: FolderColumns(order: ["name", "size"], widths: ["name": 300], hidden: ["size"]))

    @Test func savedViewsSurviveAndReset() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = tmp.url.appending(path: "new/views.json")
        let folder = URL(filePath: "/a/b")
        let store = FolderViewStore(file: file)
        store.setView(view, for: folder)
        try store.save()
        let again = FolderViewStore(file: file)
        #expect(again.view(for: folder) == view)
        again.reset(folder)
        #expect(again.view(for: folder) == nil)
        again.setView(view, for: folder)
        again.resetAll()
        #expect(again.view(for: folder) == nil)
    }

    @Test func keepsTheFoldersUsedLast() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = tmp.url.appending(path: "views.json")
        let store = FolderViewStore(file: file)
        for n in 0..<FolderViewStore.limit { store.setView(view, for: URL(filePath: "/f\(n)")) }
        _ = store.view(for: URL(filePath: "/f0"))
        store.setView(view, for: URL(filePath: "/new"))
        try store.save()
        let again = FolderViewStore(file: file)
        #expect(again.view(for: URL(filePath: "/f1")) == nil)
        #expect(again.view(for: URL(filePath: "/f0")) == view)
    }

    @Test func corruptFileFallsBackToDefaults() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = tmp.url.appending(path: "views.json")
        try Data("{nonsense".utf8).write(to: file)
        #expect(FolderViewStore(file: file).view(for: tmp.url) == nil)
    }
}

@Suite struct PositionMemoryTests {
    private func url(_ path: String) -> URL { URL(filePath: path) }
    private func position(_ name: String) -> FolderPosition {
        FolderPosition(topRow: url(name), offset: 3, selection: [url(name)])
    }

    @Test func historyEntriesKeepTheirOwnPositions() {
        var history = NavigationHistory(start: url("/a"))
        history.visit(url("/b"), leaving: position("/a/1"))
        history.visit(url("/a"), leaving: position("/b/1"))
        #expect(history.entryPosition == nil)
        _ = history.goBack(leaving: position("/a/2"))
        #expect(history.entryPosition == position("/b/1"))
        _ = history.goBack()
        #expect(history.entryPosition == position("/a/1"))
        _ = history.goForward()
        _ = history.goForward()
        #expect(history.entryPosition == position("/a/2"))
    }

    @Test func missingItemsDropOut() {
        let position = FolderPosition(topRow: url("/a/x"), offset: 1, selection: [url("/a/x"), url("/a/y")])
        let left = position.restricted(to: [url("/a/y")])
        #expect(left.topRow == nil)
        #expect(left.selection == [url("/a/y")])
    }

    @Test func sessionKeeps200Folders() {
        var memory = PositionMemory()
        for n in 0...200 { memory.remember(position("/x"), for: url("/f\(n)")) }
        #expect(memory.position(for: url("/f0")) == nil)
        #expect(memory.position(for: url("/f1")) != nil)
    }
}

@Suite struct SizeCacheTests {
    @Test func cachedUntilFolderChangesOrCleared() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("d")
        try tmp.file("d/a", bytes: 10)
        let cache = SizeCache()
        #expect(await cache.cachedSize(of: folder) == nil)
        #expect(try await cache.size(of: folder) == 10)
        #expect(await cache.cachedSize(of: folder) == 10)
        try tmp.file("d/b", bytes: 5)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: folder.lexicalPath)
        #expect(try await cache.size(of: folder) == 15)
        await cache.removeAll()
        #expect(await cache.cachedSize(of: folder) == nil)
    }

    @Test func cancelledSumIsNotKept() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let cache = SizeCache()
        let folder = tmp.url
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await cache.size(of: folder)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await cache.cachedSize(of: tmp.url) == nil)
    }
}
