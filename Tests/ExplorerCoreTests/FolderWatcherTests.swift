import Foundation
import Testing
@testable import ExplorerCore

/// Events received from a watcher.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [FolderWatcher.Event] = []

    var events: [FolderWatcher.Event] { lock.withLock { recorded } }

    func record(_ event: FolderWatcher.Event) { lock.withLock { recorded.append(event) } }

    /// True as soon as `event` has arrived, false after 3 s without it.
    func receives(_ event: FolderWatcher.Event) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while !events.contains(event) {
            if ContinuousClock.now > deadline { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }
}

/// A started watcher on `folder`. Waits first, so that the events of setting up are not seen.
private func watch(_ folder: URL) async throws -> (FolderWatcher, Recorder) {
    try await Task.sleep(for: .milliseconds(500))
    let recorder = Recorder()
    let watcher = FolderWatcher(folder: folder) { recorder.record($0) }
    watcher.start()
    watcher.waitUntilStarted()
    return (watcher, recorder)
}

@Suite struct FolderWatcherTests {
    @Test func createFileFires() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let (watcher, recorder) = try await watch(tmp.url)
        defer { watcher.stop() }

        try tmp.file("a")

        #expect(try await recorder.receives(.contentsChanged))
    }

    @Test func deleteFileFires() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("a")
        let (watcher, recorder) = try await watch(tmp.url)
        defer { watcher.stop() }

        try FileManager.default.removeItem(at: file)

        #expect(try await recorder.receives(.contentsChanged))
    }

    @Test func grandchildChangeIgnored() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("sub")
        let (watcher, recorder) = try await watch(tmp.url)
        defer { watcher.stop() }

        try tmp.file("sub/x")
        try await Task.sleep(for: .seconds(1))

        #expect(recorder.events == [])
    }

    @Test func aRescanOnlyCountsForTheFolderItsChildrenOrAbove() {
        func concerns(_ path: String) -> Bool { FolderWatcher.rescanConcerns(path, folder: "/a/b") }
        for path in ["/a/b", "/a/b/", "/a/b/c", "/a/b/c/", "/a", "/a/", "/"] { #expect(concerns(path), "\(path)") }
        for path in ["/a/b/c/d", "/a/b/c/d/e/", "/a/bc", "/a/c", "/x"] { #expect(!concerns(path), "\(path)") }
        #expect(FolderWatcher.rescanConcerns("/x", folder: "/"))
        #expect(!FolderWatcher.rescanConcerns("/x/y", folder: "/"))
    }

    @Test func burstIsCoalesced() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let (watcher, recorder) = try await watch(tmp.url)
        defer { watcher.stop() }

        for i in 0..<500 { try tmp.file("f\(i)") }
        #expect(try await recorder.receives(.contentsChanged))
        try await Task.sleep(for: .seconds(1))

        #expect(recorder.events.count <= 3)
    }

    @Test func folderRemovalReportsGone() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let sub = try tmp.dir("sub")
        try tmp.file("sub/a")
        let (watcher, recorder) = try await watch(sub)
        defer { watcher.stop() }

        try FileManager.default.removeItem(at: sub)

        #expect(try await recorder.receives(.folderGone))
    }

    @Test func folderRenameReportsGone() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let sub = try tmp.dir("sub")
        let (watcher, recorder) = try await watch(sub)
        defer { watcher.stop() }

        try FileManager.default.moveItem(at: sub, to: tmp.url.appending(path: "moved"))

        #expect(try await recorder.receives(.folderGone))
    }

    @Test func ancestorRenameReportsGone() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let a = try tmp.dir("a")
        let b = try tmp.dir("a/b")
        let (watcher, recorder) = try await watch(b)
        defer { watcher.stop() }

        try FileManager.default.moveItem(at: a, to: tmp.url.appending(path: "moved"))

        #expect(try await recorder.receives(.folderGone))
    }

    @Test func aMissingFolderIsNoticedWhenItAppears() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = tmp.url.appending(path: "a/b", directoryHint: .isDirectory)
        let (watcher, recorder) = try await watch(folder)
        defer { watcher.stop() }
        #expect(try await recorder.receives(.folderGone))

        // One level at a time, so that the watcher has to follow.
        try tmp.dir("a")
        try await Task.sleep(for: .seconds(1))
        #expect(!recorder.events.contains(.contentsChanged))
        try tmp.dir("a/b")
        #expect(try await recorder.receives(.contentsChanged))

        // And from then on it is the folder itself that is watched.
        try await Task.sleep(for: .seconds(1))
        let before = recorder.events.count
        try tmp.file("a/b/x")
        try await Task.sleep(for: .seconds(1))
        #expect(recorder.events.count > before)
    }

    @Test func stopSilences() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let (watcher, recorder) = try await watch(tmp.url)

        watcher.stop()
        watcher.stop()
        try tmp.file("a")
        try await Task.sleep(for: .seconds(1))

        #expect(recorder.events == [])
    }
}
