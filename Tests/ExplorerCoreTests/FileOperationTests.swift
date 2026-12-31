import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

struct FileOperationTests {
    private let tmp: TempDir
    private let from: URL
    private let to: URL

    init() throws {
        tmp = try TempDir()
        from = try tmp.dir("from")
        to = try tmp.dir("to")
    }

    private func file(_ path: String, _ text: String = "x") throws -> URL {
        let url = tmp.url.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(text, to: url)
        return url
    }

    private func dir(_ path: String) throws -> URL {
        let url = tmp.url.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func at(_ path: String) -> URL { tmp.url.appending(path: path) }

    // MARK: Copy

    @Test(arguments: [true, false])
    func copyPreservesContentsLinksAndMetadata(allowClone: Bool) async throws {
        defer { tmp.remove() }
        let source = try dir("from/folder")
        let inner = try file("from/folder/sub/a.txt", "alpha")
        _ = try file("from/folder/.hidden", "h")
        _ = try file("from/folder/Tool.app/Contents/Info.plist", "p")
        try tmp.symlink("from/folder/link", to: "sub/a.txt")
        try tmp.symlink("from/folder/broken", to: "nowhere")
        #expect(setxattr(inner.plainPath, "test.attr", "v", 1, 0, 0) == 0)
        #expect(setxattr(source.plainPath, "test.folder", "v", 1, 0, 0) == 0)
        let date = Date(timeIntervalSince1970: 1_000_000)
        for url in [inner, at("from/folder/sub"), source] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.plainPath)
        }

        let result = await Answers().run(.copy([source], to: to), on: FileOperationQueue(allowClone: allowClone))

        #expect(result.errors.isEmpty)
        #expect(!result.cancelled)
        #expect(tree(at("to/folder")) == tree(source))
        #expect(at("to/folder/sub/a.txt").text == "alpha")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: at("to/folder/link").plainPath) == "sub/a.txt")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: at("to/folder/broken").plainPath) == "nowhere")
        #expect(getxattr(at("to/folder/sub/a.txt").plainPath, "test.attr", nil, 0, 0, 0) == 1)
        #expect(getxattr(at("to/folder").plainPath, "test.folder", nil, 0, 0, 0) == 1)
        for path in ["to/folder/sub/a.txt", "to/folder/sub", "to/folder"] {
            let attributes = try FileManager.default.attributesOfItem(atPath: at(path).plainPath)
            #expect(attributes[.modificationDate] as? Date == date, "\(path)")
        }
        #expect(result.created.map(\.plainPath) == [at("to/folder").plainPath])
        #expect(result.undo?.steps.count == 1)
    }

    @Test func copyOfASymlinkCopiesTheLink() async throws {
        defer { tmp.remove() }
        _ = try dir("from/real")
        let link = try tmp.symlink("from/link", to: "real")

        let result = await Answers().run(.copy([link], to: to))

        #expect(result.errors.isEmpty)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: at("to/link").plainPath) == "real")
    }

    @Test func copyIntoTheSameFolderNumbersTheName() async throws {
        defer { tmp.remove() }
        let source = try file("from/a.txt")

        _ = await Answers().run(.copy([source], to: from))

        #expect(tree(from) == ["a - Copy.txt", "a.txt"])
    }

    @Test func aFolderCannotGoInsideItself() async throws {
        defer { tmp.remove() }
        let inner = try dir("from/a/b")
        let answers = Answers()

        _ = await answers.run(.copy([at("from/a")], to: inner))
        _ = await answers.run(.move([at("from/a")], to: inner))

        #expect(answers.errors.count == 2)
        #expect(tree(from) == ["a", "a/b"])
    }

    @Test func aLockedFileIsCopiedWithItsLock() async throws {
        defer { tmp.remove() }
        let source = try file("from/a.txt")
        chflags(source.plainPath, UInt32(UF_IMMUTABLE))
        defer {
            chflags(source.plainPath, 0)
            chflags(at("to/a.txt").plainPath, 0)
        }

        let result = await Answers().run(.copy([source], to: to))

        #expect(result.errors.isEmpty)
        #expect(FileSystem.info(at("to/a.txt").plainPath)?.st_flags == UInt32(UF_IMMUTABLE))
        #expect(tree(to) == ["a.txt"])
    }

    // MARK: Move

    @Test func moveWithinAVolumeIsARename() async throws {
        defer { tmp.remove() }
        _ = try file("from/folder/a.txt")
        let inode = try #require(FileSystem.info(at("from/folder").plainPath)).st_ino

        let result = await Answers().run(.move([at("from/folder")], to: to))

        #expect(FileSystem.info(at("to/folder").plainPath)?.st_ino == inode)
        #expect(tree(from).isEmpty)
        #expect(result.undo?.steps == [.moveBack(
            from: URL(filePath: at("to/folder").plainPath, directoryHint: .isDirectory),
            to: URL(filePath: at("from/folder").plainPath, directoryHint: .isDirectory)
        )])
    }

    @Test func moveIntoTheSameFolderDoesNothing() async throws {
        defer { tmp.remove() }
        let source = try file("from/a.txt")

        let result = await Answers().run(.move([source], to: from))

        #expect(tree(from) == ["a.txt"])
        #expect(result.undo == nil)
    }

    // MARK: Conflicts

    @Test(arguments: [false, true])
    func foldersMergeAndOnlyFilesConflict(moving: Bool) async throws {
        defer { tmp.remove() }
        _ = try file("from/folder/same.txt", "new")
        _ = try file("from/folder/sub/only-source.txt")
        _ = try file("from/folder/.DS_Store")
        _ = try file("to/folder/same.txt", "old")
        _ = try file("to/folder/sub/only-target.txt")
        _ = try file("to/folder/.DS_Store")
        let answers = Answers(conflict: .keepBoth)
        let source = at("from/folder")

        let result = await answers.run(moving ? .move([source], to: to) : .copy([source], to: to))
        defer { result.removeTrashed() }

        #expect(answers.conflicts.map(\.existing.plainPath) == [at("to/folder/same.txt").plainPath])
        #expect(tree(at("to/folder")) == [
            ".DS_Store", "same (2).txt", "same.txt", "sub", "sub/only-source.txt", "sub/only-target.txt",
        ])
        #expect(at("to/folder/same.txt").text == "old")
        #expect(at("to/folder/same (2).txt").text == "new")
        #expect(source.exists != moving)
    }

    @Test(arguments: [false, true])
    func replaceSendsTheOldItemToTheTrash(moving: Bool) async throws {
        defer { tmp.remove() }
        let name = "replace-\(UUID().uuidString).txt"
        let source = try file("from/\(name)", "new")
        let existing = try file("to/\(name)", "old")

        let result = await Answers(conflict: .replace).run(
            moving ? .move([source], to: to) : .copy([source], to: to)
        )
        defer { result.removeTrashed() }

        #expect(existing.text == "new")
        #expect(source.exists != moving)
        let steps = try #require(result.undo?.steps)
        guard case let .restoreFromTrash(trashURL, original) = steps.first else {
            Issue.record("not trashed: \(steps)")
            return
        }
        #expect(original.plainPath == existing.plainPath)
        #expect(trashURL.plainPath.contains("/.Trash"))
        #expect(trashURL.text == "old")
        #expect(steps.count == 2)
    }

    @Test func replaceNeverTrashesAFolderHoldingTheSource() async throws {
        defer { tmp.remove() }
        let source = try file("to/x/x", "keep")
        let answers = Answers(conflict: .replace)

        _ = await answers.run(.move([source], to: to))

        #expect(source.text == "keep")
        #expect(answers.errors.count == 1)
    }

    @Test func applyToAllAsksOnce() async throws {
        defer { tmp.remove() }
        var sources: [URL] = []
        for name in ["a", "b", "c"] {
            sources.append(try file("from/\(name)", "new"))
            _ = try file("to/\(name)", "old")
        }
        let answers = Answers(conflict: .keepBoth, applyToAll: true)

        _ = await answers.run(.copy(sources, to: to))

        #expect(answers.conflicts.count == 1)
        #expect(answers.conflicts.first?.remaining == 2)
        #expect(tree(to) == ["a", "a (2)", "b", "b (2)", "c", "c (2)"])
    }

    /// "a" and "d" are files over files, "b" a file over a folder, "c" a folder over a file.
    @Test func replaceForAllStopsWhereTheKindsDiffer() async throws {
        defer { tmp.remove() }
        let bin = try tmp.dir("bin")
        var hooks = EngineHooks()
        hooks.trashItem = { url in
            let target = bin.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
        _ = try file("from/c/inside", "new")
        let sources = [try file("from/a", "new"), try file("from/b", "new"), at("from/c"), try file("from/d", "new")]
        for name in ["a", "b/kept", "c", "d"] { _ = try file("to/\(name)", "old") }
        let answers = Answers(conflict: .replace, applyToAll: true)

        _ = await answers.run(.copy(sources, to: to), on: FileOperationQueue(allowClone: true, hooks: hooks))

        #expect(answers.conflicts.map(\.existing.lastPathComponent) == ["a", "b", "c"])
        #expect(at("to/d").text == "new")
    }

    @Test func skipLeavesBoth() async throws {
        defer { tmp.remove() }
        let source = try file("from/a", "new")
        _ = try file("to/a", "old")
        let answers = Answers(conflict: .skip)

        let result = await answers.run(.move([source], to: to))

        #expect(source.text == "new")
        #expect(at("to/a").text == "old")
        #expect(result.undo == nil)
        #expect(answers.conflicts.count == 1)
    }

    // MARK: Cancel and errors

    @Test(arguments: [false, true])
    func cancelMidFileLeavesNoPartialTarget(replacing: Bool) async throws {
        defer { tmp.remove() }
        let source = try tmp.file("from/large", bytes: 32 << 20)
        if replacing { _ = try file("to/large", "old") }
        let chunks = Atomic<Int>(0)
        let queue = FileOperationQueue(allowClone: false, hooks: EngineHooks(didCopyChunk: { _, cancel in
            chunks.add(1, ordering: .relaxed)
            cancel()
        }))

        let result = await Answers(conflict: .replace).run(.copy([source], to: to), on: queue)

        #expect(chunks.load(ordering: .relaxed) > 0)
        #expect(result.cancelled)
        #expect(result.created.isEmpty)
        #expect(result.undo == nil)
        #expect(tree(to) == (replacing ? ["large"] : []))
        if replacing { #expect(at("to/large").text == "old") }
        #expect(FileSystem.info(source.plainPath)?.st_size == 32 << 20)
    }

    @Test func handleCancelStopsTheOperation() async throws {
        defer { tmp.remove() }
        let source = try file("from/a", "new")
        _ = try file("to/a", "old")
        let handle = Mutex<OperationHandle?>(nil)
        let queue = FileOperationQueue()
        let started = await queue.run(.move([source], to: to), conflicts: { _ in
            while handle.withLock({ $0 == nil }) { await Task.yield() }
            handle.withLock { $0?.cancel() }
            return (.replace, false)
        }, errors: { _ in (.skip, false) })
        handle.withLock { $0 = started }

        let result = await started.result

        #expect(result.cancelled)
        #expect(source.text == "new")
        #expect(at("to/a").text == "old")
    }

    @Test func unreadableItemIsReportedAndSkipped() async throws {
        defer { tmp.remove() }
        let locked = try file("from/folder/locked")
        _ = try file("from/folder/open")
        chmod(locked.plainPath, 0)
        defer { chmod(locked.plainPath, 0o644) }
        let answers = Answers()

        let result = await answers.run(
            .copy([at("from/folder")], to: to), on: FileOperationQueue(allowClone: false)
        )

        #expect(answers.errors.map(\.url.plainPath) == [locked.plainPath])
        #expect(result.errors.count == 1)
        #expect(tree(at("to/folder")) == ["open"])
    }

    @Test func retryRunsTheItemAgain() async throws {
        defer { tmp.remove() }
        let source = try file("from/a")
        chflags(source.plainPath, UInt32(UF_IMMUTABLE))
        defer { chflags(source.plainPath, 0) }
        let path = source.plainPath
        let answers = Answers(error: { _, count in
            guard count == 1 else { return .cancel }
            chflags(path, 0)
            return .retry
        })

        let result = await answers.run(.move([source], to: to))

        #expect(answers.errors.count == 1)
        #expect(result.errors.isEmpty)
        #expect(tree(to) == ["a"])
    }

    @Test func errorCancelStops() async throws {
        defer { tmp.remove() }
        let second = try file("from/b")

        let result = await Answers(error: { _, _ in .cancel }).run(.move([at("from/missing"), second], to: to))

        #expect(result.cancelled)
        #expect(result.errors.count == 1)
        #expect(second.exists)
    }

    @Test func vanishedSourceIsAnError() async throws {
        defer { tmp.remove() }
        let other = try file("from/b")
        let answers = Answers()

        let result = await answers.run(.copy([at("from/missing"), other], to: to))

        #expect(answers.errors.map(\.url.plainPath) == [at("from/missing").plainPath])
        #expect(result.errors.count == 1)
        #expect(tree(to) == ["b"])
    }

    @Test func skipAllAsksOnce() async throws {
        defer { tmp.remove() }
        let answers = Answers(errorsToAll: true)

        let result = await answers.run(.copy([at("from/a"), at("from/b"), at("from/c")], to: to))

        #expect(answers.errors.count == 1)
        #expect(result.errors.count == 3)
    }

    @Test func retryIsNeverApplyToAll() async throws {
        defer { tmp.remove() }
        let answers = Answers(errorsToAll: true, error: { _, count in count < 3 ? .retry : .skip })

        let result = await answers.run(.copy([at("from/a")], to: to))

        #expect(answers.errors.count == 3)
        #expect(result.errors.count == 1)
    }

    // MARK: Cancelled folder copies

    @Test(arguments: [false, true])
    func cancelledFolderCopyGoesToTheTrash(replacing: Bool) async throws {
        defer { tmp.remove() }
        let first = try file("from/first")
        let name = "partial-\(UUID().uuidString)"
        _ = try file("from/\(name)/sub/a")
        _ = try file("from/\(name)/sub/b")
        if replacing { _ = try file("to/\(name)", "old") }
        let trashed = Mutex<[URL]>([])
        let queue = FileOperationQueue(allowClone: true, hooks: EngineHooks(
            didTransferItem: { source, cancel in if source.lastPathComponent == "a" { cancel() } },
            didTrashPartialCopy: { url in trashed.withLock { $0.append(url) } }
        ))
        defer { for url in trashed.withLock({ $0 }) { try? FileManager.default.removeItem(at: url) } }

        let result = await Answers(conflict: .replace).run(.copy([first, at("from/\(name)")], to: to), on: queue)
        defer { result.removeTrashed() }

        #expect(result.cancelled)
        #expect(trashed.withLock { $0.count } == 1)
        #expect(tree(to) == (replacing ? ["first", name] : ["first"]))
        if replacing { #expect(at("to/\(name)").text == "old") }
        #expect(result.created.map(\.plainPath) == [at("to/first").plainPath])
        #expect(result.undo?.steps == [.trashCreated(URL(filePath: at("to/first").plainPath, directoryHint: .notDirectory))])
        #expect(tree(at("from/\(name)")) == ["sub", "sub/a", "sub/b"])
    }

    // MARK: Trash, delete

    @Test func trashRecordsWhereItemsWent() async throws {
        defer { tmp.remove() }
        let source = try file("from/trash-\(UUID().uuidString)", "t")
        let link = try tmp.symlink("from/link-\(UUID().uuidString)", to: "../to")

        let result = await Answers().run(.trash([source, link]))
        defer { result.removeTrashed() }

        #expect(tree(from).isEmpty)
        #expect(to.exists)
        #expect(result.undo?.steps.count == 2)
        guard case let .restoreFromTrash(trashURL, _) = result.undo?.steps.first else {
            Issue.record("not trashed")
            return
        }
        #expect(trashURL.text == "t")
    }

    @Test func deletePermanently() async throws {
        defer { tmp.remove() }
        _ = try file("from/folder/sub/a")
        let kept = try file("to/kept")
        try tmp.symlink("from/folder/link", to: to.plainPath)

        let result = await Answers().run(.deletePermanently([at("from/folder")]))

        #expect(result.errors.isEmpty)
        #expect(result.undo == nil)
        #expect(tree(from).isEmpty)
        #expect(kept.exists)
    }

    @Test func deleteKeepsWhatIsLocked() async throws {
        defer { tmp.remove() }
        let locked = try file("from/folder/locked")
        _ = try file("from/folder/open")
        chflags(locked.plainPath, UInt32(UF_IMMUTABLE))
        defer { chflags(locked.plainPath, 0) }
        let answers = Answers()

        _ = await answers.run(.deletePermanently([at("from/folder")]))

        #expect(answers.errors.count == 1)
        #expect(tree(from) == ["folder", "folder/locked"])
    }

    // MARK: New items, rename, duplicate

    @Test func createsFoldersAndFiles() async throws {
        defer { tmp.remove() }
        let template = try file("template.md", "# title")

        for _ in 1...2 {
            _ = await Answers().run(.createFolder(in: to, name: nil))
            _ = await Answers().run(.createFile(in: to, name: nil, template: nil))
        }
        let copy = await Answers().run(.createFile(in: to, name: nil, template: template))
        let named = await Answers().run(.createFile(in: to, name: "notes.md", template: template))

        #expect(tree(to) == [
            "New Text Document (2).txt", "New Text Document.txt", "New folder", "New folder (2)",
            "notes.md", "template.md",
        ])
        #expect(at("to/template.md").text == "# title")
        #expect(at("to/notes.md").text == "# title")
        #expect(copy.created.map(\.plainPath) == [at("to/template.md").plainPath])
        #expect(named.undo?.steps.count == 1)
    }

    @Test func rename() async throws {
        defer { tmp.remove() }
        let source = try file("from/a.txt", "a")
        _ = try file("from/taken", "t")
        let answers = Answers()

        _ = await answers.run(.rename(source, to: "taken"))
        _ = await answers.run(.rename(source, to: "x/y"))
        #expect(answers.errors.count == 2)
        #expect(source.text == "a")
        #expect(at("from/taken").text == "t")

        let result = await answers.run(.rename(source, to: "A.txt"))
        #expect(tree(from) == ["A.txt", "taken"])
        #expect(result.undo?.steps.count == 1)
        #expect(answers.errors.count == 2)
    }

    @Test func duplicate() async throws {
        defer { tmp.remove() }
        let source = try file("from/a.txt")
        _ = try file("from/v1.0/inner")

        let first = await Answers().run(.duplicate([source, at("from/v1.0")]))
        _ = await Answers().run(.duplicate([source]))

        #expect(tree(from) == [
            "a - Copy (2).txt", "a - Copy.txt", "a.txt", "v1.0", "v1.0 - Copy", "v1.0 - Copy/inner", "v1.0/inner",
        ])
        #expect(first.created.count == 2)
    }

    // MARK: Merge Into

    @Test func mergeIntoTrashesTheEmptiedSource() async throws {
        defer { tmp.remove() }
        let source = try dir("from/merge-\(UUID().uuidString)")
        try write("a", to: source.appending(path: "a"))
        _ = try file("to/b")

        let result = await Answers().run(.mergeInto(source: source, target: to))
        defer { result.removeTrashed() }

        #expect(result.errors.isEmpty)
        #expect(tree(to) == ["a", "b"])
        #expect(!source.exists)
        guard case let .restoreFromTrash(_, original) = result.undo?.steps.last else {
            Issue.record("the emptied source was not trashed")
            return
        }
        #expect(original.plainPath == source.plainPath)
    }

    @Test func mergeTrashesEveryEmptiedFolder() async throws {
        defer { tmp.remove() }
        _ = try file("from/folder/sub/a")
        _ = try dir("to/folder/sub")

        let result = await Answers().run(.move([at("from/folder")], to: to))

        defer { result.removeTrashed() }

        #expect(result.errors.isEmpty)
        #expect(tree(from).isEmpty)
        let steps = result.undo?.steps ?? []
        #expect(steps.count == 3)
        #expect(steps.filter { if case .restoreFromTrash = $0 { true } else { false } }.count == 2)
    }

    @Test func mergeIntoKeepsASourceWithSkippedItems() async throws {
        defer { tmp.remove() }
        _ = try file("from/a", "new")
        _ = try file("to/a", "old")

        _ = await Answers(conflict: .skip).run(.mergeInto(source: from, target: to))

        #expect(at("from/a").text == "new")
        #expect(at("to/a").text == "old")
    }

    @Test func mergeIntoItselfIsRefused() async throws {
        defer { tmp.remove() }
        let inner = try dir("from/inner")
        let answers = Answers()

        _ = await answers.run(.mergeInto(source: from, target: inner))
        _ = await answers.run(.mergeInto(source: from, target: from))

        #expect(answers.errors.count == 2)
        #expect(from.exists)
    }

    // MARK: Progress

    @Test func progressEndsComplete() async throws {
        defer { tmp.remove() }
        for index in 0..<5 { try tmp.file("from/\(index)", bytes: 1000) }
        let handle = await Answers().start(.copy([from], to: to), on: FileOperationQueue())

        var updates: [OperationProgress] = []
        for await update in handle.progress { updates.append(update) }

        let last = try #require(updates.last)
        #expect(last.completedItems == 5)
        #expect(last.totalItems == 5)
        #expect(last.completedBytes == 5000)
        #expect(last.totalBytes == 5000)
    }
}
