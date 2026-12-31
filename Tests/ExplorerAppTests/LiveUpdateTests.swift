import AppKit
import ExplorerCore
import Testing
@testable import ExplorerApp

/// A watcher that only reports what a test tells it to.
private final class FakeWatcher: FolderWatching {
    let folder: URL
    let change: @Sendable () -> Void

    init(folder: URL, handler: @escaping @Sendable (FolderWatcher.Event) -> Void) {
        self.folder = folder
        change = { handler(.contentsChanged) }
    }

    func start() {}
    func stop() {}
    func started() async {}
}

/// Time that only passes when a test says so.
@MainActor private final class FakeClock {
    var now = ContinuousClock.now
    /// How long each wait asked for was.
    private(set) var waits: [Duration] = []
    private var isAwake = false

    var pacing: BrowserState.Pacing {
        BrowserState.Pacing(
            now: { self.now },
            sleep: { duration in
                self.waits.append(duration)
                while !self.isAwake { try await Task.sleep(for: .milliseconds(1)) }
                self.isAwake = false
                self.now += duration
            }
        )
    }

    func wake() { isAwake = true }
}

/// Most of these stand in the watcher and drive the changes themselves, so that none depends on
/// when FSEvents reports what. Two go through the real one.
@Suite @MainActor struct LiveUpdateTests {
    private final class Watchers {
        var made: [FakeWatcher] = []
    }

    private func makeFolder() throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "LiveUpdateTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func makeState(
        _ folder: URL, watchers: Watchers = Watchers(), clock: FakeClock = FakeClock()
    ) -> BrowserState {
        BrowserState(
            history: NavigationHistory(start: folder), persists: false, pacing: clock.pacing,
            makeWatcher: { folder, handler in
                let watcher = FakeWatcher(folder: folder, handler: handler)
                watchers.made.append(watcher)
                return watcher
            }
        )
    }

    /// True as soon as `condition` holds. The deadline only bounds a failure, so it is generous.
    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// Lets what a watcher's handler sent to the main actor arrive, and be listed.
    private func delivered(_ state: BrowserState) async {
        await Task { @MainActor in }.value
        await state.settle()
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
        #expect(try await eventually { state.listedFolder != nil && state.isDetailed })

        let file = folder.appending(path: "new.txt")
        try Data().write(to: file)
        #expect(try await eventually { names(state) == ["new.txt"] })

        try FileManager.default.removeItem(at: file)
        #expect(try await eventually { names(state) == [] })
    }

    /// F5, or coming Back, while the folder is not there must not lose sight of it.
    @Test func aFolderThatGoesAndComesBackAcrossAReload() async throws {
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
        state.reload()
        await state.settle()
        await state.watching()
        try FileManager.default.moveItem(at: moved, to: folder)

        #expect(try await eventually { state.listingError == nil && names(state) == ["x"] })
    }

    @Test func changesDuringALoadCauseExactlyOneMore() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = makeState(folder)
        var loads = 0
        state.onListed = { if $0 { loads += 1 } }

        // Nothing of the load can be applied while these run.
        state.reload()
        for _ in 0..<5 { state.folderChanged() }
        await state.settle()
        #expect(loads == 2)

        // With no load running, a change starts one.
        state.folderChanged()
        await state.settle()
        #expect(loads == 3)
    }

    @Test func anUnchangedListingIsNotPublishedAgain() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a")
        try Data().write(to: file)
        let state = makeState(folder)
        state.reload()
        await state.settle()
        var published = 0
        state.onChange = { published += 1 }
        let revision = state.revision

        state.folderChanged()
        await state.settle()
        #expect(state.revision == revision && published == 0)

        // Asked for, it is published all the same: the table may be waiting for it.
        state.reload()
        await state.settle()
        #expect(state.revision == revision + 1 && published == 1)

        // The same name with another size.
        try Data("x".utf8).write(to: file)
        state.folderChanged()
        await state.settle()
        #expect(published == 2)
        #expect(state.items.map(\.size) == [1])
    }

    @Test func changesAfterASlowListingWaitAndAreGathered() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = FakeClock()
        let state = makeState(folder, clock: clock)
        var loads = 0
        state.onListed = { if $0 { loads += 1 } }
        state.reload()
        clock.now += .milliseconds(301)
        await state.settle()

        for _ in 0..<5 { state.folderChanged() }
        #expect(try await eventually { !clock.waits.isEmpty })
        #expect(loads == 1)
        clock.wake()
        await state.settle()
        #expect(loads == 2)
        #expect(clock.waits == [.seconds(1)])

        // That one was quick, so the next change is listed at once.
        state.folderChanged()
        await state.settle()
        #expect(loads == 3)
        #expect(clock.waits.count == 1)
    }

    @Test func aReloadThatIsAskedForDoesNotWait() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = FakeClock()
        let state = makeState(folder, clock: clock)
        var loads = 0
        state.onListed = { if $0 { loads += 1 } }
        state.reload()
        clock.now += .seconds(2)
        await state.settle()
        state.folderChanged()

        state.reload()
        await state.settle()
        #expect(loads == 2)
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
        let state = makeState(folder)
        let controller = FileTableViewController(state: state, persists: false)
        controller.view.frame = window.contentLayoutRect
        window.contentView?.addSubview(controller.view)
        window.layoutIfNeeded()
        state.onChange = { controller.update() }
        let scroll = try #require(controller.view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        state.reload()
        await state.settle()
        #expect(table.numberOfRows == 100)

        func selected() -> [String] { table.selectedRowIndexes.map { state.items[$0].name } }
        func isVisible(_ row: Int) -> Bool { table.rows(in: table.visibleRect).contains(row) }
        table.selectRowIndexes([60, 61], byExtendingSelection: false)
        table.scrollRowToVisible(70)
        let origin = scroll.contentView.bounds.origin
        #expect(origin.y > 0)
        #expect(controller.isSelectionUsers)

        try Data().write(to: file("z"))
        try FileManager.default.removeItem(at: file("f100"))
        state.folderChanged()
        await state.settle()
        #expect(names(state).first == "f101" && names(state).last == "z")

        #expect(selected() == ["f160", "f161"])
        #expect(isVisible(59) && isVisible(60))
        #expect(scroll.contentView.bounds.origin == origin)
        #expect(controller.isSelectionUsers)

        // What is left of the selection is still the user's.
        try FileManager.default.removeItem(at: file("f161"))
        state.folderChanged()
        await state.settle()

        #expect(selected() == ["f160"])
        #expect(controller.isSelectionUsers)

        // Hiding what was selected is the user's doing, as a refresh is.
        controller.willRefresh()
        try FileManager.default.removeItem(at: file("f160"))
        state.showHidden = true
        await state.settle()
        #expect(selected() == [])
        #expect(controller.isSelectionUsers)
    }

    @Test func onlyTheCurrentFolderIsFollowed() async throws {
        let first = try makeFolder()
        let second = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let watchers = Watchers()
        let state = makeState(first, watchers: watchers)
        state.reload()
        state.navigate(to: second)
        await state.settle()
        #expect(watchers.made.map(\.folder) == [first, second])
        let revision = state.revision

        try Data().write(to: first.appending(path: "old"))
        try Data().write(to: second.appending(path: "new"))
        watchers.made[0].change()
        await delivered(state)
        #expect(state.revision == revision)

        watchers.made[1].change()
        await delivered(state)
        #expect(names(state) == ["new"])
    }

    @Test func nothingIsListedAfterStopping() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let watchers = Watchers()
        let state = makeState(folder, watchers: watchers)
        state.reload()
        await state.settle()
        let revision = state.revision

        state.stopWatching()
        try Data().write(to: folder.appending(path: "new"))
        watchers.made[0].change()
        await delivered(state)

        #expect(state.revision == revision)
    }
}
