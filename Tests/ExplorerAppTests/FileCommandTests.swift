import AppKit
import ExplorerCore
import Testing
@testable import ExplorerApp

@Suite @MainActor struct FileCommandTests {
    private func key(
        _ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false
    ) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: code
        ))
    }

    private func dispatcher(ran: @escaping (Command) -> Void) -> CommandDispatcher {
        let dispatcher = CommandDispatcher(bindings: .defaults)
        for command in Command.allCases { dispatcher.handlers[command] = { ran(command) } }
        return dispatcher
    }

    @Test func keysRunFileCommands() throws {
        var ran: [Command] = []
        let dispatcher = dispatcher { ran.append($0) }
        let events = [
            try key(51, "\u{7F}"), try key(51, "\u{7F}", .command), try key(51, "\u{7F}", .shift),
            try key(51, "\u{7F}", [.command, .option]), try key(120, "\u{F705}", .function),
            try key(45, "N", [.command, .shift]), try key(2, "d", .command), try key(6, "z", .command),
            try key(6, "Z", [.command, .shift]),
        ]
        for event in events { #expect(dispatcher.handle(event, firstResponderIsTextInput: false)) }
        #expect(ran == [
            .moveToTrash, .moveToTrash, .deletePermanently, .deletePermanently, .rename, .newFolder, .duplicate,
            .undo, .redo,
        ])
    }

    /// Whatever has the keys, a text field keeps the ones that edit it.
    @Test func textInputKeepsEditingKeys() throws {
        var ran: [Command] = []
        let dispatcher = dispatcher { ran.append($0) }
        for event in [
            try key(51, "\u{7F}"), try key(51, "\u{7F}", .command), try key(51, "\u{7F}", .shift),
            try key(6, "z", .command), try key(6, "Z", [.command, .shift]), try key(120, "\u{F705}"),
        ] {
            #expect(!dispatcher.handle(event, firstResponderIsTextInput: true))
        }
        #expect(ran.isEmpty)
    }

    @Test func unavailableCommandsLeaveTheKey() throws {
        let dispatcher = dispatcher { _ in Issue.record("must not run") }
        dispatcher.isAvailable = { _ in false }
        #expect(!dispatcher.handle(try key(51, "\u{7F}"), firstResponderIsTextInput: false))
    }

    @Test func aHeldKeyActsOnce() throws {
        var ran: [Command] = []
        let dispatcher = dispatcher { ran.append($0) }
        #expect(dispatcher.handle(try key(51, "\u{7F}", isRepeat: true), firstResponderIsTextInput: false))
        #expect(ran.isEmpty)
    }

    @Test func selectionMovesToTheNextRow() {
        func row(_ removed: [Int], of count: Int) -> Int? {
            FileTableViewController.rowToSelect(afterRemoving: IndexSet(removed), count: count)
        }
        #expect(row([1], of: 4) == 2)
        #expect(row([0, 2], of: 4) == 3)
        #expect(row([3], of: 4) == 2)
        #expect(row([1, 3], of: 4) == 0)
        #expect(row([2, 3], of: 4) == 1)
        #expect(row([0, 1], of: 2) == nil)
        #expect(row([], of: 2) == nil)
    }

    @Test func namesThatCannotBeUsed() {
        for name in ["", ".", "..", "a/b", "a:b", String(repeating: "x", count: 256)] {
            #expect(OperationsController.renameProblem(name, old: "old.txt") != nil, "\(name)")
        }
        #expect(OperationsController.renameProblem("new.txt", old: "old.txt") == nil)
        #expect(OperationsController.renameProblem("a:c", old: "a:b") == nil)
    }

    // MARK: - The table

    @MainActor private struct Fixture {
        let folder: URL
        let window: NSWindow
        let state: BrowserState
        let controller: FileTableViewController
        let table: NSTableView

        func file(_ name: String) -> URL { folder.appending(path: name) }
        var selected: [String] { controller.selectedItems.map(\.name) }
        var renameField: NSTextField? {
            (table.superview?.subviews ?? []).compactMap { $0 as? NSTextField }
                .first { $0.accessibilityIdentifier() == "renameField" }
        }

        func close() {
            state.stopWatching()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func makeFixture(_ names: [String]) async throws -> Fixture {
        let folder = URL.temporaryDirectory
            .appending(path: "FileCommandTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names { try Data().write(to: folder.appending(path: name)) }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let state = BrowserState(start: folder, persists: false)
        let controller = FileTableViewController(state: state, persists: false)
        controller.view.frame = window.contentLayoutRect
        window.contentView?.addSubview(controller.view)
        window.layoutIfNeeded()
        state.onChange = { controller.update() }
        let scroll = try #require(controller.view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        state.reload()
        #expect(try await eventually { state.isDetailed && table.numberOfRows == names.count })
        return Fixture(folder: folder, window: window, state: state, controller: controller, table: table)
    }

    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    @Test func liveReloadsDoNotEndARename() async throws {
        let fixture = try await makeFixture(["b.txt", "c.txt"])
        defer { fixture.close() }
        var committed: [String] = []
        fixture.controller.onRename = { committed.append($1) }
        fixture.controller.beginRename(fixture.file("b.txt"))
        let field = try #require(fixture.renameField)
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(fixture.window.firstResponder === editor)
        // The name without its extension.
        #expect(editor.selectedRange() == NSRange(location: 0, length: 1))
        editor.insertText("typed", replacementRange: editor.selectedRange())
        let before = field.frame

        // A file that sorts before the edited one moves its row down, and the editor with it.
        try Data().write(to: fixture.file("a.txt"))
        #expect(try await eventually { fixture.table.numberOfRows == 3 })
        try await Task.sleep(for: .milliseconds(300))

        #expect(fixture.controller.isRenaming)
        #expect(fixture.window.firstResponder === editor)
        #expect(field.stringValue == "typed.txt")
        #expect(field.frame.minY == before.minY + fixture.table.rowHeight)
        #expect(committed.isEmpty)

        _ = field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(committed == ["typed.txt"])
        #expect(!fixture.controller.isRenaming)
        #expect(fixture.window.firstResponder === fixture.table)
    }

    @Test func escapeAndAVanishedItemEndARenameWithoutApplyingIt() async throws {
        let fixture = try await makeFixture(["a.txt", "b.txt"])
        defer { fixture.close() }
        fixture.controller.onRename = { _, _ in Issue.record("nothing to apply") }
        fixture.controller.beginRename(fixture.file("a.txt"))
        let field = try #require(fixture.renameField)
        let editor = try #require(field.currentEditor() as? NSTextView)
        _ = field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        #expect(!fixture.controller.isRenaming)
        #expect(fixture.window.firstResponder === fixture.table)

        fixture.controller.beginRename(fixture.file("b.txt"))
        try FileManager.default.removeItem(at: fixture.file("b.txt"))
        #expect(try await eventually { !fixture.controller.isRenaming })
        #expect(fixture.renameField == nil)
    }

    @Test func focusElsewhereCommits() async throws {
        let fixture = try await makeFixture(["a.txt"])
        defer { fixture.close() }
        var committed: [String] = []
        fixture.controller.onRename = { committed.append($1) }
        fixture.controller.beginRename(fixture.file("a.txt"))
        fixture.window.makeFirstResponder(fixture.table)
        #expect(committed == ["a.txt"])
        #expect(!fixture.controller.isRenaming)
    }

    @Test func whatAnOperationMadeIsSelectedOnceListed() async throws {
        let fixture = try await makeFixture(["a", "b"])
        defer { fixture.close() }
        fixture.controller.selectWhenListed([fixture.file("c")], ticket: fixture.controller.selectionTicket)
        #expect(fixture.selected == ["a"])
        try Data().write(to: fixture.file("c"))
        #expect(try await eventually { fixture.selected == ["c"] })
        #expect(!fixture.controller.isSelectionUsers)
    }

    @Test func theUsersSelectionWinsOverAnOperations() async throws {
        let fixture = try await makeFixture(["a", "b"])
        defer { fixture.close() }
        let ticket = fixture.controller.selectionTicket
        fixture.table.selectRowIndexes([1], byExtendingSelection: false)
        fixture.controller.selectWhenListed([fixture.file("a")], ticket: ticket)
        #expect(fixture.selected == ["b"])
    }

    /// ⌘Z in the rename field undoes typing, never files.
    @Test func theTableIsOutOfTheRenameFieldsResponderChain() async throws {
        let fixture = try await makeFixture(["a"])
        defer { fixture.close() }
        fixture.controller.beginRename(fixture.file("a"))
        var responder = fixture.window.firstResponder
        while let next = responder {
            #expect(next !== fixture.table)
            responder = next.nextResponder
        }
    }

    @Test func trashAndUndo() async throws {
        let fixture = try await makeFixture(["a-\(UUID().uuidString)", "b"])
        defer { fixture.close() }
        let operations = OperationsController(playsSounds: false)
        let target = OperationsTarget(window: fixture.window, table: fixture.controller, state: fixture.state)
        #expect(operations.undoTitle == nil)

        // Selected by the user, as by a click.
        fixture.table.selectRowIndexes([1], byExtendingSelection: false)
        fixture.table.selectRowIndexes([0], byExtendingSelection: false)
        operations.moveToTrash(target)
        #expect(fixture.selected == ["b"])
        #expect(try await eventually { fixture.table.numberOfRows == 1 && operations.undoTitle != nil })
        #expect(operations.undoTitle == "Undo Move to Trash")

        operations.undo(target)
        #expect(try await eventually { fixture.table.numberOfRows == 2 && fixture.selected.first?.hasPrefix("a-") == true })
        #expect(operations.redoTitle == "Redo Move to Trash")
    }

    /// ⌫ is "back" to a Windows user: what the app selected itself must survive it.
    @Test func onlyTheUsersSelectionIsRemoved() async throws {
        let fixture = try await makeFixture(["a", "b"])
        defer { fixture.close() }
        let operations = OperationsController(playsSounds: false)
        let target = OperationsTarget(window: fixture.window, table: fixture.controller, state: fixture.state)
        func refused() async throws -> Bool {
            let selected = fixture.selected
            operations.moveToTrash(target)
            operations.deletePermanently(target)
            try await Task.sleep(for: .milliseconds(300))
            return !selected.isEmpty && fixture.selected == selected && fixture.window.attachedSheet == nil
                && FileManager.default.fileExists(atPath: fixture.file("a").path)
                && FileManager.default.fileExists(atPath: fixture.file("b").path)
        }

        // On arriving.
        #expect(try await refused())

        // Keys that select nothing new.
        fixture.window.makeFirstResponder(fixture.table)
        for characters in [" ", "a", "z"] {
            fixture.table.keyDown(with: try key(0, characters))
            #expect(!fixture.controller.isSelectionUsers, "\(characters)")
        }
        #expect(try await refused())

        // What an operation selects.
        fixture.table.selectRowIndexes([1], byExtendingSelection: false)
        fixture.controller.selectWhenListed([fixture.file("a")], ticket: fixture.controller.selectionTicket)
        #expect(fixture.selected == ["a"])
        #expect(try await refused())
    }

    @Test func aRestoredSelectionIsNotTheUsers() async throws {
        let fixture = try await makeFixture(["a", "b"])
        defer { fixture.close() }
        fixture.table.selectRowIndexes([1], byExtendingSelection: false)
        #expect(fixture.controller.isSelectionUsers)
        let place = WindowState(
            history: fixture.state.history, bookmark: nil, selection: [fixture.file("a").path], scroll: nil
        )
        fixture.controller.restore(place)
        try Data().write(to: fixture.file("c"))
        #expect(try await eventually { fixture.table.numberOfRows == 3 })
        #expect(fixture.selected == ["a"])
        #expect(!fixture.controller.isSelectionUsers)
    }

    @Test func newFolderStartsRenaming() async throws {
        let fixture = try await makeFixture(["a"])
        defer { fixture.close() }
        let operations = OperationsController(playsSounds: false)
        let target = OperationsTarget(window: fixture.window, table: fixture.controller, state: fixture.state)

        operations.newFolder(target)

        #expect(try await eventually { fixture.controller.isRenaming })
        #expect(fixture.renameField?.stringValue == "New folder")
        #expect(fixture.selected == ["New folder"])
    }
}
