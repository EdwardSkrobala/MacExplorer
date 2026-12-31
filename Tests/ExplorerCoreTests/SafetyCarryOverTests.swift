import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

/// The M3 safety carry-overs that cut, paste and drag and drop make reachable.
struct SafetyCarryOverTests {
    private let tmp: TempDir
    /// Names are unique to each test, so that cleaning the Trash can never reach another's item.
    private let tag = String(UUID().uuidString.prefix(8))

    init() throws { tmp = try TempDir() }

    private func at(_ path: String) -> URL { tmp.url.appending(path: path) }

    @discardableResult
    private func file(_ path: String, _ text: String = "x") throws -> URL {
        let url = tmp.url.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(text, to: url)
        return url
    }

    @discardableResult
    private func dir(_ path: String) throws -> URL {
        let url = tmp.url.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func queue(_ hooks: EngineHooks) -> FileOperationQueue {
        FileOperationQueue(allowClone: true, hooks: hooks)
    }

    private func perform(
        _ operation: FileOperation, in journal: UndoJournal, on queue: FileOperationQueue
    ) async -> OperationResult {
        await journal.perform(operation, using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) })
    }

    // MARK: Protected sources

    @Test(arguments: [ErrorChoice.skip, .cancel])
    func movingAProtectedFolderMovesNothingOfIt(choice: ErrorChoice) async throws {
        defer { tmp.remove() }
        try file("home/Documents/kept")
        try file("plain")
        try dir("to")
        let answers = Answers(error: { _, _ in choice })
        let queue = queue(EngineHooks(home: at("home").plainPath))

        let result = await answers.run(.move([at("plain"), at("home/Documents")], to: at("to")), on: queue)

        #expect(answers.errors.count == 1)
        #expect(tree(at("home")) == ["Documents", "Documents/kept"])
        #expect(tree(at("to")) == (choice == .skip ? ["plain"] : []))
        #expect(result.cancelled == (choice == .cancel))
    }

    @Test func movingAProtectedFolderWhereItAlreadyIsDoesNothing() async throws {
        defer { tmp.remove() }
        try file("home/Documents/kept")
        let answers = Answers()

        _ = await answers.run(
            .move([at("home/Documents")], to: at("home")), on: queue(EngineHooks(home: at("home").plainPath))
        )

        #expect(answers.errors.isEmpty)
    }

    // MARK: Into itself

    @Test(arguments: [false, true], ["folder", "folder/sub", "link"])
    func aFolderDoesNotGoIntoItself(moving: Bool, destination: String) async throws {
        defer { tmp.remove() }
        try file("folder/sub/a")
        try file("first")
        try tmp.symlink("link", to: "folder/sub")
        let answers = Answers(error: { _, _ in .cancel })
        let sources = [at("first"), at("folder")]

        _ = await answers.run(moving ? .move(sources, to: at(destination)) : .copy(sources, to: at(destination)))

        #expect(answers.errors.map(\.message) == ["A folder cannot be put inside itself."])
        // Refused before even the first item went.
        #expect(tree(at("folder")) == ["sub", "sub/a"])
        #expect(at("first").exists)
    }

    // MARK: Same folder through a link

    @Test(arguments: [false, true])
    func theSameFolderIsKnownThroughALinkedParent(moving: Bool) async throws {
        defer { tmp.remove() }
        try file("real/a.txt")
        try tmp.symlink("link", to: "real")
        let answers = Answers(conflict: .replace)
        let source = at("link/a.txt")

        _ = await answers.run(moving ? .move([source], to: at("real")) : .copy([source], to: at("real")))
        _ = await answers.run(moving ? .move([at("real/a.txt")], to: at("link")) : .copy([at("real/a.txt")], to: at("link")))

        #expect(answers.errors.isEmpty)
        #expect(answers.conflicts.isEmpty)
        #expect(tree(at("real")) == (moving ? ["a.txt"] : ["a - Copy (2).txt", "a - Copy.txt", "a.txt"]))
    }

    // MARK: Replace that fails

    @Test func aFailedMovePutsTheReplacedItemBack() async throws {
        defer { tmp.remove() }
        let name = "a-\(tag)"
        let source = try file("from/\(name)", "new")
        try file("to/\(name)", "old")
        let answers = Answers(conflict: .replace)

        let result = await answers.run(
            .move([source], to: at("to")), on: queue(EngineHooks(renameIntoPlace: { _, _ in EACCES }))
        )
        defer { result.removeTrashed() }

        #expect(answers.errors.count == 1)
        #expect(source.text == "new")
        #expect(at("to/\(name)").text == "old")
        #expect(result.undo == nil)
    }

    @Test(arguments: [false, true])
    func anotherVolumeFoundLateDoesNotLeaveTheReplacedItemInTheTrash(copyFails: Bool) async throws {
        defer { tmp.remove() }
        let name = "a-\(tag)"
        let source = try file("from/\(name)", "new")
        try file("to/\(name)", "old")
        if copyFails { chmod(source.plainPath, 0) }
        defer { chmod(source.plainPath, 0o644) }
        let answers = Answers(conflict: .replace)

        let result = await answers.run(
            .move([source], to: at("to")), on: queue(EngineHooks(renameIntoPlace: { _, _ in EXDEV }))
        )
        defer { result.removeTrashed() }

        #expect(at("to/\(name)").text == (copyFails ? "old" : "new"))
        #expect(source.exists == copyFails)
        #expect(answers.errors.count == (copyFails ? 1 : 0))
        #expect(result.undo?.steps.count == (copyFails ? nil : 2))
    }

    // MARK: Something turns up at the target

    enum Late: CaseIterable { case rename, fileCopy, folderCopy }

    @Test(arguments: Late.allCases)
    func anItemThatTurnsUpAtTheTargetIsAskedAbout(_ kind: Late) async throws {
        defer { tmp.remove() }
        try dir("to")
        let source = kind == .folderCopy ? try dir("from/a") : try file("from/a", "new")
        if kind == .folderCopy { try file("from/a/inner") }
        let target = at("to/a")
        let once = Mutex(true)
        let queue = queue(EngineHooks(willCommit: { path in
            guard path == target.plainPath, once.withLock({ let first = $0; $0 = false; return first }) else { return }
            try? write("late", to: target)
        }))
        let answers = Answers(conflict: .keepBoth)

        _ = await answers.run(kind == .rename ? .move([source], to: at("to")) : .copy([source], to: at("to")), on: queue)

        #expect(answers.errors.map(\.message) == [])
        #expect(answers.conflicts.map(\.existing.plainPath) == [target.plainPath])
        #expect(target.text == "late")
        #expect(at("to/a (2)").exists)
        #expect(source.exists != (kind == .rename))
    }

    // MARK: Undo acts only on the item it recorded

    enum Recorded: CaseIterable { case created, moved, renamed, trashed }

    @Test(arguments: [Recorded.created, .trashed])
    func undoRefusesAnotherItemOfTheSameName(_ kind: Recorded) async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        let queue = FileOperationQueue()
        let a = try file("from/a-\(tag)", "original")
        try dir("to")
        let operation: FileOperation
        var subject: URL
        switch kind {
        case .created: (operation, subject) = (.copy([a], to: at("to")), at("to/a-\(tag)"))
        case .moved: (operation, subject) = (.move([a], to: at("to")), at("to/a-\(tag)"))
        case .renamed: (operation, subject) = (.rename(a, to: "b-\(tag)"), at("from/b-\(tag)"))
        case .trashed: (operation, subject) = (.trash([a]), a)
        }
        let done = await perform(operation, in: journal, on: queue)
        defer { done.removeTrashed() }
        if kind == .trashed, case let .restoreFromTrash(trashURL, _) = done.undo?.steps.first { subject = trashURL }
        // The other is made while the first still exists, so that it cannot get the same inode.
        let other = try file("other", "other")
        #expect(rename(other.plainPath, subject.plainPath) == 0)

        let result = await journal.undo(using: queue)
        defer { result?.removeTrashed() }

        #expect(result?.errors.count == 1)
        #expect(result?.errors.first?.message.contains("replaced by another item") == true)
        #expect(subject.text == "other")
        if kind == .trashed { try? FileManager.default.removeItem(at: subject) }
    }

    /// As an app's atomic save does it: a new file renamed over the old one.
    private func saveAnew(_ url: URL, _ text: String) throws {
        let new = try file("save-\(UUID().uuidString)", text)
        #expect(rename(new.plainPath, url.plainPath) == 0)
    }

    @Test(arguments: [Recorded.renamed, .moved])
    func undoTakesBackAFileSavedAnew(_ kind: Recorded) async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        let queue = FileOperationQueue()
        let a = try file("from/a", "original")
        try dir("to")
        let subject = kind == .renamed ? at("from/b") : at("to/a")
        _ = await perform(kind == .renamed ? .rename(a, to: "b") : .move([a], to: at("to")), in: journal, on: queue)
        try saveAnew(subject, "saved")

        let result = await journal.undo(using: queue)

        #expect(result?.errors.count == 0)
        #expect(a.text == "saved")
        #expect(!subject.exists)
    }

    @Test(arguments: [false, true])
    func undoRefusesAFolderWhereTheItemWas(wasFolder: Bool) async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        let queue = FileOperationQueue()
        let a = wasFolder ? try dir("from/a") : try file("from/a")
        _ = await perform(.rename(a, to: "b"), in: journal, on: queue)
        // Made while the first still exists, so that it cannot get the same inode.
        try file("other/inner", "other")
        try FileManager.default.moveItem(at: at("from/b"), to: at("aside"))
        try FileManager.default.moveItem(at: at("other"), to: at("from/b"))

        let result = await journal.undo(using: queue)

        #expect(result?.errors.first?.message.contains("replaced by another item") == true)
        #expect(at("from/b/inner").text == "other")
        #expect(!at("from/a").exists)
    }

    @Test func undoOfACopyKeepsAFileSavedAnew() async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        let queue = FileOperationQueue()
        let a = try file("from/a-\(tag)", "original")
        try dir("to")
        let done = await perform(.copy([a], to: at("to")), in: journal, on: queue)
        defer { done.removeTrashed() }
        try saveAnew(at("to/a-\(tag)"), "saved")

        let result = await journal.undo(using: queue)
        defer { result?.removeTrashed() }

        #expect(result?.errors.count == 1)
        #expect(at("to/a-\(tag)").text == "saved")
    }

    @Test func undoOfABatchRenameTakesBackAllWithOneSavedAnew() async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        let queue = FileOperationQueue()
        let a = try file("from/a", "a")
        let b = try file("from/b", "b")
        _ = await perform(.batchRename([(a, "c"), (b, "d")]), in: journal, on: queue)
        try saveAnew(at("from/c"), "saved")

        let result = await journal.undo(using: queue)

        #expect(result?.errors.count == 0)
        #expect(a.text == "saved")
        #expect(b.text == "b")
    }

    @Test func olderGroupsSurviveAFolderMadeAgain() async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        let queue = queue(EngineHooks(hasNoTrash: true))
        try file("target/b")
        _ = await perform(.createFolder(in: tmp.url, name: "made"), in: journal, on: queue)
        try file("made/a")
        _ = await perform(.mergeInto(source: at("made"), target: at("target")), in: journal, on: queue)

        #expect(await journal.undo(using: queue)?.errors.map(\.message) == [])
        // The folder is a new one now, and still the one "New Folder" made.
        let older = await journal.undo(using: queue)

        #expect(older?.errors.map(\.message).allSatisfy { !$0.contains("replaced by another item") } == true)
    }
}
