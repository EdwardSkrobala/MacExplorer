import AppKit
import ExplorerCore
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

    /// F5, or coming Back, while the folder is not there must not lose sight of it.
    @Test func aReloadWhileGoneStillNoticesTheFolderReturning() async throws {
        let parent = try makeFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = parent.appending(path: "a", directoryHint: .isDirectory)
        let moved = parent.appending(path: "b", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let state = BrowserState(start: folder, persists: false)
        defer { state.stopWatching() }
        state.reload()
        #expect(try await eventually { state.listedFolder != nil })

        try FileManager.default.moveItem(at: folder, to: moved)
        #expect(try await eventually { isGone(state) })
        state.reload()
        try await Task.sleep(for: .seconds(1))
        try FileManager.default.moveItem(at: moved, to: folder)

        #expect(try await eventually { state.listingError == nil })
    }

    @Test func changesDuringALoadCauseExactlyOneMore() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await Task.sleep(for: .milliseconds(500))
        let state = BrowserState(start: folder, persists: false)
        defer { state.stopWatching() }
        var loads = 0
        state.onListed = { if $0 { loads += 1 } }

        // Nothing of the load can be applied while these run.
        state.reload()
        for _ in 0..<5 { state.folderChanged() }
        #expect(try await eventually { loads == 2 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(loads == 2)

        // With no load running, a change starts one.
        state.folderChanged()
        #expect(try await eventually { loads == 3 })
    }

    @Test func liveChangesKeepSelectionAndScroll() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String) -> URL { folder.appending(path: name) }
        for i in 100..<200 { try Data().write(to: file("f\(i)")) }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let state = BrowserState(start: folder, persists: false)
        defer { state.stopWatching() }
        let controller = FileTableViewController(state: state, persists: false)
        controller.view.frame = window.contentLayoutRect
        window.contentView?.addSubview(controller.view)
        window.layoutIfNeeded()
        state.onChange = { controller.update() }
        let scroll = try #require(controller.view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        state.reload()
        #expect(try await eventually { table.numberOfRows == 100 })

        func selected() -> [String] { table.selectedRowIndexes.map { state.items[$0].name } }
        func isVisible(_ row: Int) -> Bool { table.rows(in: table.visibleRect).contains(row) }
        table.selectRowIndexes([60, 61], byExtendingSelection: false)
        table.scrollRowToVisible(70)
        let origin = scroll.contentView.bounds.origin
        #expect(origin.y > 0)
        #expect(controller.isSelectionUsers)

        try Data().write(to: file("z"))
        try FileManager.default.removeItem(at: file("f100"))
        #expect(try await eventually { names(state).last == "z" && names(state).first == "f101" })

        #expect(selected() == ["f160", "f161"])
        #expect(isVisible(59) && isVisible(60))
        #expect(scroll.contentView.bounds.origin == origin)
        #expect(controller.isSelectionUsers)

        // What is left of the selection is still the user's.
        try FileManager.default.removeItem(at: file("f161"))
        #expect(try await eventually { !names(state).contains("f161") })

        #expect(selected() == ["f160"])
        #expect(controller.isSelectionUsers)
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
        // The metadata pass too, or it would count as a change.
        #expect(try await eventually { state.listedFolder == second && state.isDetailed })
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
