import AppKit
import ExplorerCore
import Testing

@testable import ExplorerApp

@MainActor @Suite struct SelectionGestureTests {
    /// Command-A that the Edit menu has not taken reaches the table as a key, and with everything
    /// selected already there is no selection change to show that the user asked.
    @Test func commandAOnTheTableMakesTheSelectionTheUsers() async throws {
        let folder = URL.temporaryDirectory
            .appending(path: "SelectionGestureTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: "only"))
        let state = BrowserState(start: folder, persists: false)
        defer { state.stopWatching() }
        let controller = FileTableViewController(state: state, persists: false)
        controller.loadViewIfNeeded()
        state.onChange = { controller.update() }
        state.reload()
        let scroll = controller.view.subviews.compactMap { $0 as? NSScrollView }.first
        let table = try #require(scroll?.documentView as? NSTableView)
        let deadline = ContinuousClock.now + .seconds(3)
        while table.numberOfSelectedRows == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(table.numberOfSelectedRows == 1)
        #expect(!controller.isSelectionUsers)

        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0
        ))
        table.keyDown(with: event)
        #expect(controller.isSelectionUsers)
    }
}
