import ExplorerCore
import Foundation
import Testing

@testable import ExplorerApp

@MainActor @Suite struct ResumeTests {
    private func makeFolder(_ file: String) throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "ResumeTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appending(path: file))
        return folder
    }

    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// What is listed first is what the resolution says, never the folder that has gone.
    @Test func theFirstListingIsOfTheResolvedFolderAndItIsFollowed() async throws {
        let parent = try makeFolder("kept")
        defer { try? FileManager.default.removeItem(at: parent) }
        let gone = parent.appending(path: "gone", directoryHint: .isDirectory)
        let state = BrowserState(start: gone, persists: false)
        defer { state.stopWatching() }
        var errors = 0
        var resolved: WindowState.Resolution?
        state.onChange = { if state.listingError != nil { errors += 1 } }

        state.resume(Task { .fallback(parent) }) { resolved = $0 }

        #expect(try await eventually { state.listedFolder == parent && state.isDetailed })
        #expect(resolved == .fallback(parent))
        #expect(state.history.current == parent && !state.history.canGoBack)
        #expect(state.items.map(\.name) == ["kept"])
        #expect(errors == 0)

        try Data().write(to: parent.appending(path: "new"))
        #expect(try await eventually { state.items.map(\.name) == ["kept", "new"] })
    }

    @Test func goingElsewhereWhileResolvingWins() async throws {
        let first = try makeFolder("a")
        let second = try makeFolder("b")
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let state = BrowserState(start: first, persists: false)
        defer { state.stopWatching() }
        var resolved = false
        state.resume(Task { .saved }) { _ in resolved = true }
        state.navigate(to: second)

        #expect(try await eventually { state.listedFolder == second && state.isDetailed })
        #expect(!resolved)
        #expect(state.items.map(\.name) == ["b"])
    }
}
