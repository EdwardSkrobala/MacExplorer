import Foundation
import Testing
@testable import ExplorerCore

/// Names are unique to each test, so that cleaning the Trash by URL can never reach another's item.
private final class Sandbox {
    let tmp: TempDir
    let tag = String(UUID().uuidString.prefix(8))
    let queue = FileOperationQueue()
    let journal = UndoJournal()
    private var results: [OperationResult] = []

    init() throws { tmp = try TempDir() }

    func remove() {
        results.forEach { $0.removeTrashed() }
        tmp.remove()
    }

    func at(_ path: String) -> URL { tmp.url.appending(path: path) }

    @discardableResult
    func file(_ path: String, _ text: String = "x") throws -> URL {
        let url = tmp.url.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(text, to: url)
        return url
    }

    @discardableResult
    func dir(_ path: String) throws -> URL {
        let url = tmp.url.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Every path below the sandbox, files with their contents.
    func state() -> [String] {
        tree(tmp.url).map { path in at(path).text.map { "\(path)=\($0)" } ?? path }
    }

    @discardableResult
    func run(
        _ operation: FileOperation, conflict: ConflictChoice = .skip, error: ErrorChoice = .skip
    ) async -> OperationResult {

        let result = await journal.perform(
            operation, using: queue, conflicts: { _ in (conflict, false) }, errors: { _ in (error, false) }
        )
        results.append(result)
        return result
    }

    @discardableResult
    func undo() async -> OperationResult? {
        let result = await journal.undo(using: queue)
        if let result { results.append(result) }
        return result
    }

    @discardableResult
    func redo(conflict: ConflictChoice = .skip) async -> OperationResult? {
        let result = await journal.redo(
            using: queue, conflicts: { _ in (conflict, false) }, errors: { _ in (.skip, false) }
        )
        if let result { results.append(result) }
        return result
    }
}

enum Scenario: CaseIterable {
    case copy, copyReplacing, move, moveKeepingBoth, moveReplacing, moveMerging, trash, createFolder,
         createFile, createFromTemplate, rename, renameCaseOnly, duplicate, merge, mergeWithFinderFile
}

struct UndoJournalTests {
    private func prepare(_ scenario: Scenario, in box: Sandbox) throws -> (FileOperation, ConflictChoice) {
        let t = box.tag
        let a = try box.file("from/a-\(t).txt", "alpha")
        try box.file("from/folder-\(t)/inner-\(t)", "inner")
        try box.dir("to")
        let folder = box.at("from/folder-\(t)")
        let to = box.at("to")
        switch scenario {
        case .copy: return (.copy([a, folder], to: to), .skip)
        case .copyReplacing:
            try box.file("to/a-\(t).txt", "old")
            return (.copy([a], to: to), .replace)
        case .move: return (.move([a, folder], to: to), .skip)
        case .moveKeepingBoth:
            try box.file("to/a-\(t).txt", "old")
            return (.move([a], to: to), .keepBoth)
        case .moveReplacing:
            try box.file("to/a-\(t).txt", "old")
            return (.move([a], to: to), .replace)
        case .moveMerging:
            try box.file("to/folder-\(t)/other-\(t)", "other")
            return (.move([folder], to: to), .skip)
        case .trash: return (.trash([a, folder]), .skip)
        case .createFolder: return (.createFolder(in: to, name: nil), .skip)
        case .createFile: return (.createFile(in: to, name: "new-\(t).txt", template: nil), .skip)
        case .createFromTemplate: return (.createFile(in: to, name: nil, template: a), .skip)
        case .rename: return (.rename(folder, to: "renamed-\(t)"), .skip)
        case .renameCaseOnly: return (.rename(a, to: "A-\(t).TXT"), .skip)
        case .duplicate: return (.duplicate([a, folder]), .skip)
        case .merge:
            try box.file("to/kept-\(t)", "kept")
            return (.mergeInto(source: folder, target: to), .skip)
        case .mergeWithFinderFile:
            try box.file("from/folder-\(t)/.DS_Store", "source")
            try box.file("to/.DS_Store", "target")
            return (.mergeInto(source: folder, target: to), .skip)
        }
    }

    @Test(arguments: Scenario.allCases)
    func undoAndRedoRestoreTheExactState(_ scenario: Scenario) async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let (operation, conflict) = try prepare(scenario, in: box)
        let before = box.state()

        let done = await box.run(operation, conflict: conflict)
        #expect(done.errors.isEmpty)
        let after = box.state()
        #expect(after != before)

        for _ in 0..<2 {
            let undone = await box.undo()
            #expect(undone?.errors.map(\.message) == [])
            #expect(box.state() == before)
            let redone = await box.redo(conflict: conflict)
            #expect(redone?.errors.map(\.message) == [])
            #expect(box.state() == after)
        }
    }

    @Test func titlesNameTheOperation() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let a = try box.file("a-\(box.tag)")
        #expect(await box.journal.undoTitle == nil)
        #expect(await !box.journal.canUndo)
        #expect(await box.undo() == nil)
        #expect(await box.redo() == nil)

        await box.run(.trash([a]))
        #expect(await box.journal.undoTitle == "Undo Move to Trash")
        #expect(await box.journal.redoTitle == nil)

        await box.undo()
        #expect(await box.journal.redoTitle == "Redo Move to Trash")
        #expect(await box.journal.canRedo)
        #expect(await !box.journal.canUndo)
    }

    @Test(arguments: [true, false])
    func undoOfAnItemChangedSinceFailsAndDropsTheGroup(renamed: Bool) async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let t = box.tag
        await box.run(.createFolder(in: box.tmp.url, name: "first-\(t)"))
        await box.run(.createFile(in: box.tmp.url, name: "second-\(t)", template: nil))
        if renamed {
            try FileManager.default.moveItem(at: box.at("second-\(t)"), to: box.at("elsewhere-\(t)"))
        } else {
            try FileManager.default.removeItem(at: box.at("second-\(t)"))
        }
        let expected = box.state()

        let failed = await box.undo()

        #expect(failed?.errors.count == 1)
        #expect(failed?.cancelled == false)
        #expect(box.state() == expected)
        #expect(await box.journal.redoTitle == nil)
        #expect(await box.journal.undoTitle == "Undo New Folder")
        #expect(await box.undo()?.errors.isEmpty == true)
        #expect(!box.at("first-\(t)").exists)
    }

    @Test func restoreNeverOverwrites() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let a = try box.file("a-\(box.tag)", "trashed")
        let done = await box.run(.trash([a]))
        try write("newer", to: a)

        let result = await box.undo()

        #expect(result?.errors.count == 1)
        #expect(a.text == "newer")
        guard case let .restoreFromTrash(trashURL, _) = done.undo?.steps.first else {
            Issue.record("nothing was trashed")
            return
        }
        #expect(trashURL.text == "trashed")
        #expect(await !box.journal.canRedo)
    }

    @Test func undoStopsAtTheFirstFailedStep() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let t = box.tag
        let names = ["a-\(t)", "b-\(t)", "c-\(t)"]
        let sources = try names.map { try box.file("from/\($0)") }
        try box.dir("to")
        await box.run(.move(sources, to: box.at("to")))
        // Reverted last first: "c" goes back, "b" cannot, "a" is not tried.
        try box.file("from/b-\(t)", "in the way")

        let result = await box.undo()

        #expect(result?.errors.map(\.url.lastPathComponent) == ["b-\(t)"])
        #expect(result?.cancelled == false)
        #expect(tree(box.at("from")) == ["b-\(t)", "c-\(t)"])
        #expect(tree(box.at("to")) == ["a-\(t)", "b-\(t)"])
        #expect(box.at("from/b-\(t)").text == "in the way")
        #expect(await !box.journal.canUndo)
        #expect(await !box.journal.canRedo)
    }

    @Test func renameIsNotUndoneOntoAnotherItem() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let a = try box.file("a-\(box.tag)", "renamed")
        await box.run(.rename(a, to: "b-\(box.tag)"))
        try write("newer", to: a)

        #expect(await box.undo()?.errors.count == 1)
        #expect(a.text == "newer")
        #expect(box.at("b-\(box.tag)").text == "renamed")
    }

    @Test func recreateFolderAcceptsOneThatExistsButNotAFile() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let existing = try box.dir("existing")
        let file = try box.file("file")
        let operation = FileOperation.createFolder(in: box.tmp.url, name: nil)

        await box.journal.push(UndoRecord(title: "T", steps: [.recreateFolder(existing, FolderAttributes())]), redoing: operation)
        #expect(await box.undo()?.errors.isEmpty == true)

        await box.journal.push(UndoRecord(title: "T", steps: [.recreateFolder(file, FolderAttributes())]), redoing: operation)
        #expect(await box.undo()?.errors.count == 1)
        #expect(file.text == "x")
    }

    @Test func aNewActionClearsRedo() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        await box.run(.createFolder(in: box.tmp.url, name: "one-\(box.tag)"))
        await box.undo()
        #expect(await box.journal.canRedo)

        await box.run(.createFolder(in: box.tmp.url, name: "two-\(box.tag)"))

        #expect(await !box.journal.canRedo)
    }

    @Test func permanentDeletePushesNothing() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let a = try box.file("a")

        await box.run(.deletePermanently([a]))

        #expect(!a.exists)
        #expect(await !box.journal.canUndo)
    }

    @Test func theStackHoldsAHundredGroups() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let folder = try box.dir("folder")
        for number in 0...100 {
            await box.journal.push(
                UndoRecord(title: "\(number)", steps: [.recreateFolder(folder, FolderAttributes())]),
                redoing: .createFolder(in: box.tmp.url, name: nil)
            )
        }

        var titles: [String] = []
        while let title = await box.journal.undoTitle {
            titles.append(title)
            await box.undo()
        }

        #expect(titles == (1...100).reversed().map { "Undo \($0)" })
    }

    // MARK: Redo after a partial original

    enum Partial: CaseIterable { case trash, move, copy, duplicate }

    @Test(arguments: Partial.allCases, [ErrorChoice.skip, .cancel])
    func redoDoesOnlyWhatWasUndone(_ kind: Partial, choice: ErrorChoice) async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let t = box.tag
        let a = try box.file("from/a-\(t)")
        let missing = box.at("from/b-\(t)")
        let c = try box.file("from/c-\(t)")
        let to = try box.dir("to")
        let sources = [a, missing, c]
        let operation: FileOperation = switch kind {
        case .trash: .trash(sources)
        case .move: .move(sources, to: to)
        case .copy: .copy(sources, to: to)
        case .duplicate: .duplicate(sources)
        }
        let before = box.state()

        let done = await box.run(operation, error: choice)
        #expect(done.errors.count == 1)
        #expect(done.cancelled == (choice == .cancel))
        let after = box.state()
        await box.undo()
        #expect(box.state() == before)
        // What failed would work now, and must still be left alone.
        try write("late", to: missing)
        await box.redo()

        #expect(box.state() == (after + ["from/b-\(t)=late"]).sorted { $0.prefix { $0 != "=" } < $1.prefix { $0 != "=" } })
    }

    @Test(arguments: [true, false])
    func aPartlyDoneFolderCanBeUndoneButNotRedone(merging: Bool) async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let t = box.tag
        try box.file("from/folder-\(t)/a")
        let locked = try box.file("from/folder-\(t)/b")
        try box.dir("to/folder-\(t)")
        #expect(chflags(locked.plainPath, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(locked.plainPath, 0) }
        let folder = box.at("from/folder-\(t)")
        let before = box.state()

        let done = await box.run(
            merging ? .mergeInto(source: folder, target: box.at("to/folder-\(t)")) : .move([folder], to: box.at("to"))
        )
        #expect(done.errors.count == 1)
        #expect(await box.undo()?.errors.isEmpty == true)

        #expect(box.state() == before)
        #expect(await !box.journal.canRedo)
        #expect(await box.redo() == nil)
    }

    // MARK: Operations in flight

    @Test func nothingIsUndoneWhileAnOperationRuns() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let t = box.tag
        let folder = box.at("folder-\(t)")
        await box.run(.createFolder(in: box.tmp.url, name: "folder-\(t)"))
        let a = try box.file("from/a-\(t)", "new")
        try box.file("folder-\(t)/a-\(t)", "old")
        let (asked, askedContinuation) = AsyncStream.makeStream(of: Void.self)
        let (answer, answerContinuation) = AsyncStream.makeStream(of: Void.self)
        let journal = box.journal
        let queue = box.queue
        let move = Task {
            await journal.perform(.move([a], to: folder), using: queue, conflicts: { _ in
                askedContinuation.yield()
                for await _ in answer { break }
                return (.keepBoth, false)
            }, errors: { _ in (.skip, false) })
        }
        for await _ in asked { break }

        #expect(await !journal.canUndo)
        #expect(await journal.undoTitle == nil)
        #expect(await box.undo() == nil)
        #expect(folder.exists)

        answerContinuation.yield()
        _ = await move.value
        #expect(await journal.undoTitle == "Undo Move")
    }

    @Test func anOperationThatLeavesNoRecordStillEnds() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        await box.run(.createFolder(in: box.tmp.url, name: "one-\(box.tag)"))

        await box.run(.trash([box.at("missing")]))

        #expect(await box.journal.canUndo)
    }

    // MARK: A merged folder comes back as it was

    @Test func withoutATrashAMergedFolderIsMadeAgainAsItWas() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let source = try box.dir("source")
        try box.file("source/sub/a")
        try box.dir("target/sub")
        try dress(source.appending(path: "sub"))
        try dress(source)
        try FileManager.default.setAttributes([.modificationDate: dressedDate], ofItemAtPath: source.plainPath)
        var hooks = EngineHooks()
        hooks.hasNoTrash = true
        let queue = FileOperationQueue(allowClone: true, hooks: hooks)
        let before = box.state()

        let done = await box.journal.perform(
            .mergeInto(source: source, target: box.at("target")), using: queue,
            conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
        )
        #expect(done.errors.isEmpty)
        #expect(!source.exists)
        let undone = await box.journal.undo(using: queue)

        #expect(undone?.errors.map(\.message) == [])
        #expect(box.state() == before)
        try expectDressed(source)
        try expectDressed(source.appending(path: "sub"))
        let attributes = try FileManager.default.attributesOfItem(atPath: source.plainPath)
        #expect(attributes[.modificationDate] as? Date == dressedDate)
    }

    @Test func undoOfAMergeBringsBackTheSourceFolderItself() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let source = try box.dir("source-\(box.tag)")
        try box.file("source-\(box.tag)/a")
        let target = try box.dir("target")
        try dress(source)
        let inode = FileSystem.info(source.plainPath)?.st_ino

        await box.run(.mergeInto(source: source, target: target))
        #expect(!source.exists)
        #expect(await box.undo()?.errors.isEmpty == true)

        #expect(FileSystem.info(source.plainPath)?.st_ino == inode)
        try expectDressed(source)
    }
}

private let dressedDate = Date(timeIntervalSince1970: 1_000_000)

/// Gives a folder attributes that a fresh one does not have.
private func dress(_ folder: URL) throws {
    #expect(setxattr(folder.plainPath, "test.folder", "v", 1, 0, 0) == 0)
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o700, .creationDate: dressedDate], ofItemAtPath: folder.plainPath
    )
    #expect(chflags(folder.plainPath, UInt32(UF_HIDDEN)) == 0)
}

private func expectDressed(_ folder: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: folder.plainPath)
    #expect(attributes[.posixPermissions] as? Int == 0o700)
    #expect(attributes[.creationDate] as? Date == dressedDate)
    #expect(getxattr(folder.plainPath, "test.folder", nil, 0, 0, 0) == 1)
    #expect((FileSystem.info(folder.plainPath)?.st_flags ?? 0) & UInt32(UF_HIDDEN) != 0)
}
