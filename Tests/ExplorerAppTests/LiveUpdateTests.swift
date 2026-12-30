import ExplorerCore
import Foundation
import Testing
@testable import ExplorerApp

@Suite @MainActor struct LiveUpdateTests {
    private func makeFolder() throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "LiveUpdateTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// True as soon as `condition` holds, false after 3 s without it.
    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    private func isGone(_ state: BrowserState) -> Bool {
        if case .notFound = state.listingError { true } else { false }
    }

    private func names(_ state: BrowserState) -> [String] { state.items.map(\.name) }

    @Test func changesAreListed() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = BrowserState(start: folder, persists: false)
        defer { state.stopWatching() }
        state.reload()
        #expect(try await eventually { state.listedFolder != nil })

        let file = folder.appending(path: "new.txt")
        try Data().write(to: file)
        #expect(try await eventually { names(state) == ["new.txt"] })

        try FileManager.default.removeItem(at: file)
        #expect(try await eventually { names(state) == [] })
    }

    @Test func aFolderThatGoesAndComesBack() async throws {
        let parent = try makeFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = parent.appending(path: "a", directoryHint: .isDirectory)
        let moved = parent.appending(path: "b", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appending(path: "x"))
        let state = BrowserState(start: folder, persists: false)
        defer { state.stopWatching() }
        state.reload()
        #expect(try await eventually { names(state) == ["x"] })

        try FileManager.default.moveItem(at: folder, to: moved)
        #expect(try await eventually { isGone(state) })
        #expect(state.items.isEmpty)

        try FileManager.default.moveItem(at: moved, to: folder)
        #expect(try await eventually { state.listingError == nil && names(state) == ["x"] })
    }

    @Test func onlyTheCurrentFolderIsFollowed() async throws {
        let first = try makeFolder()
        let second = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let state = BrowserState(start: first, persists: false)
        defer { state.stopWatching() }
        state.reload()
        state.navigate(to: second)
        #expect(try await eventually { state.listedFolder == second })
        let revision = state.revision

        try Data().write(to: first.appending(path: "old"))
        try await Task.sleep(for: .seconds(1))
        #expect(state.revision == revision)

        try Data().write(to: second.appending(path: "new"))
        #expect(try await eventually { names(state) == ["new"] })
    }

    @Test func nothingIsListedAfterStopping() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = BrowserState(start: folder, persists: false)
        state.reload()
        #expect(try await eventually { state.listedFolder != nil })
        try await Task.sleep(for: .seconds(1))
        let revision = state.revision

        state.stopWatching()
        try Data().write(to: folder.appending(path: "new"))
        try await Task.sleep(for: .seconds(1))

        #expect(state.revision == revision)
    }
}
