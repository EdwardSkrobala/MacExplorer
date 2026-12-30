import Foundation
import Testing
@testable import ExplorerCore

/// Counts the calls of a set watcher.
@MainActor private final class Changes {
    var count = 0

    /// True as soon as there has been a call, false after 3 s without one.
    func arrive() async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while count == 0 {
            if ContinuousClock.now > deadline { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }
}

@Suite @MainActor struct FolderSetWatcherTests {
    private func makeWatcher() -> (FolderSetWatcher, Changes) {
        let watcher = FolderSetWatcher()
        let changes = Changes()
        watcher.onChange = { changes.count += 1 }
        return (watcher, changes)
    }

    @Test func aPinThatGoesAndComesBackIsReported() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("a")
        let pin = try tmp.dir("a/pin")
        let model = SidebarModel(pinned: [pin])
        try await Task.sleep(for: .milliseconds(500))
        let (watcher, changes) = makeWatcher()
        defer { watcher.stop() }
        #expect(await watcher.watch(model.foldersToWatch()))

        try FileManager.default.moveItem(at: pin, to: tmp.url.appending(path: "a/renamed"))
        #expect(try await changes.arrive())
        // The same folder is to be watched, so there is nothing new.
        #expect(await !watcher.watch(model.foldersToWatch()))

        try await Task.sleep(for: .seconds(1))
        changes.count = 0
        try FileManager.default.moveItem(at: tmp.url.appending(path: "a/renamed"), to: pin)
        #expect(try await changes.arrive())
    }

    @Test func aWatchedFolderThatGoesIsReported() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("a")
        let pin = try tmp.dir("a/pin")
        let model = SidebarModel(pinned: [pin])
        try await Task.sleep(for: .milliseconds(500))
        let (watcher, changes) = makeWatcher()
        defer { watcher.stop() }
        _ = await watcher.watch(model.foldersToWatch())

        try FileManager.default.removeItem(at: tmp.url.appending(path: "a"))
        #expect(try await changes.arrive())
        // Now it is the folder above that is watched.
        #expect(model.foldersToWatch().map(\.lexicalPath) == [tmp.url.lexicalPath])
        #expect(await watcher.watch(model.foldersToWatch()))

        try await Task.sleep(for: .seconds(1))
        changes.count = 0
        try tmp.dir("a")
        #expect(try await changes.arrive())
    }

    @Test func stopSilences() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try await Task.sleep(for: .milliseconds(500))
        let (watcher, changes) = makeWatcher()
        _ = await watcher.watch([tmp.url])

        watcher.stop()
        try tmp.file("a")
        try await Task.sleep(for: .seconds(1))

        #expect(changes.count == 0)
    }

    @Test func pinsShareTheFolderAboveThem() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let one = try tmp.dir("one")
        let two = try tmp.dir("two")

        let folders = SidebarModel(pinned: [one, two]).foldersToWatch()

        #expect(folders.map(\.lexicalPath) == [tmp.url.lexicalPath])
    }
}
