import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

struct ArchiveServiceTests {
    private let tmp: TempDir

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

    private func link(_ path: String) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: at(path).plainPath)
    }

    /// Runs a tool the way the engine does, to build archives the app would not.
    private func tool(_ path: String, _ arguments: [String]) throws {
        let log = at("tool.log").plainPath
        try ArchiveService.run(path, arguments, output: log, errors: log, isCancelled: { false })
    }

    private func sample(in folder: String) throws -> URL {
        let top = try dir("\(folder)/My földer ☃")
        try file("\(folder)/My földer ☃/ü space.txt", "one")
        try file("\(folder)/My földer ☃/nested/deeper/b.bin", "two")
        try dir("\(folder)/My földer ☃/empty")
        try tmp.symlink("\(folder)/My földer ☃/link", to: "nested/deeper/b.bin")
        return top
    }

    private func leftovers(_ folder: URL) -> [String] {
        tree(folder).filter { $0.contains(".macexplorer-") }
    }

    @Test(arguments: ArchiveFormat.allCases)
    func roundTripOfOneFolder(format: ArchiveFormat) async throws {
        defer { tmp.remove() }
        let source = try sample(in: "in")
        let out = try dir("out")

        let compressed = await Answers().run(.compress([source], format: format))
        #expect(compressed.errors.isEmpty)
        let archive = at("in/My földer ☃.\(format.fileExtension)")
        #expect(compressed.created.map(\.plainPath) == [archive.plainPath])
        #expect(compressed.undo?.steps == [.trashCreated(compressed.created[0])])
        let moved = at("out/a.\(format.fileExtension)")
        try FileManager.default.moveItem(at: archive, to: moved)

        let extracted = await Answers().run(.extract(moved))

        #expect(extracted.errors.isEmpty)
        let result = at("out/My földer ☃")
        #expect(extracted.created.map(\.plainPath) == [result.plainPath])
        #expect(tree(result) == tree(source))
        #expect(at("out/My földer ☃/ü space.txt").text == "one")
        #expect(at("out/My földer ☃/nested/deeper/b.bin").text == "two")
        #expect(link("out/My földer ☃/link") == "nested/deeper/b.bin")
        #expect(leftovers(tmp.url).isEmpty)
        #expect(tree(out).filter { !$0.contains("/") } == ["My földer ☃", moved.lastPathComponent])
    }

    @Test(arguments: ArchiveFormat.allCases)
    func severalItemsBecomeArchiveAndExtractIntoItsFolder(format: ArchiveFormat) async throws {
        defer { tmp.remove() }
        let folder = try sample(in: "in")
        let items = [
            folder, try file("in/@at.txt", "at"), try file("in/-dash", "dash"),
            try tmp.symlink("in/alias", to: "@at.txt"),
        ]
        let name = "Archive.\(format.fileExtension)"

        let compressed = await Answers().run(.compress(items, format: format))
        #expect(compressed.errors.isEmpty)
        #expect(compressed.created.map(\.lastPathComponent) == [name])
        let again = await Answers().run(.compress(items, format: format))
        #expect(again.created.map(\.lastPathComponent) == ["Archive (2).\(format.fileExtension)"])

        let out = try dir("out")
        try FileManager.default.moveItem(at: at("in/\(name)"), to: at("out/\(name)"))
        let extracted = await Answers().run(.extract(at("out/\(name)")))

        #expect(extracted.errors.isEmpty)
        #expect(extracted.created.map(\.plainPath) == [at("out/Archive").plainPath])
        #expect(at("out/Archive/@at.txt").text == "at")
        #expect(at("out/Archive/-dash").text == "dash")
        #expect(link("out/Archive/alias") == "@at.txt")
        #expect(tree(at("out/Archive/My földer ☃")) == tree(folder))
        #expect(leftovers(out).isEmpty)
        #expect(leftovers(at("in")).isEmpty)
    }

    @Test func oneFileKeepsItsBaseNameAndExtractNeverOverwrites() async throws {
        defer { tmp.remove() }
        let source = try file("note.txt", "hello")

        let compressed = await Answers().run(.compress([source], format: .zip))
        #expect(compressed.created.map(\.lastPathComponent) == ["note.zip"])
        let extracted = await Answers().run(.extract(at("note.zip")))

        #expect(extracted.created.map(\.lastPathComponent) == ["note (2).txt"])
        #expect(at("note (2).txt").text == "hello")
        #expect(at("note.txt").text == "hello")
    }

    @Test func aDownloadedArchiveMarksWhatComesOutOfIt() async throws {
        defer { tmp.remove() }
        let source = try sample(in: "in")
        _ = await Answers().run(.compress([source], format: .zip))
        let archive = at("in/My földer ☃.zip")
        let value = "0081;00000000;Test;"
        #expect(setxattr(archive.plainPath, "com.apple.quarantine", value, value.utf8.count, 0, 0) == 0)

        _ = await Answers().run(.extract(archive))

        let file = at("in/My földer ☃ (2)/nested/deeper/b.bin")
        #expect(getxattr(file.plainPath, "com.apple.quarantine", nil, 0, 0, 0) > 0)
    }

    @Test(arguments: ["../evil.txt", "a/../../evil.txt", "/tmp/macexplorer-test-evil.txt"])
    func zipSlipIsRejected(member: String) async throws {
        defer { tmp.remove() }
        // bsdtar stores the substituted name as it is.
        try file("in/payload", "evil")
        try file("in/fine", "ok")
        let out = try dir("out")
        let archive = at("out/bad.zip")
        try tool(ArchiveService.bsdtar, [
            "-c", "-P", "--format", "zip", "-s", ",^payload$,\(member),", "-f", archive.plainPath,
            "-C", at("in").plainPath, "fine", "payload",
        ])

        let result = await Answers().run(.extract(archive))

        #expect(result.errors.count == 1)
        #expect(result.errors.first?.message.contains("points outside") == true)
        #expect(result.created.isEmpty)
        #expect(result.undo == nil)
        #expect(tree(out) == ["bad.zip"])
        #expect(!at("evil.txt").exists)
    }

    @Test(arguments: ["/etc/hosts", "../../outside", "..", "sub/up/../.."])
    func aLinkPointingOutsideIsRejected(target: String) async throws {
        defer { tmp.remove() }
        let source = try dir("in/top")
        try dir("in/top/sub")
        try tmp.symlink("in/top/sub/up", to: "..")
        try tmp.symlink("in/top/bad", to: target)
        _ = await Answers().run(.compress([source], format: .zip))
        let out = try dir("out")
        try FileManager.default.moveItem(at: at("in/top.zip"), to: at("out/top.zip"))

        let result = await Answers().run(.extract(at("out/top.zip")))

        #expect(result.errors.first?.message.contains("points outside") == true)
        #expect(tree(out) == ["top.zip"])
    }

    @Test func aLinkReachingBesideTheOneItemKeepsItWrapped() async throws {
        defer { tmp.remove() }
        try tmp.symlink("lonely", to: "neighbour")
        _ = await Answers().run(.compress([at("lonely")], format: .sevenZip))

        let result = await Answers().run(.extract(at("lonely.7z")))

        #expect(result.errors.isEmpty)
        #expect(result.created.map(\.lastPathComponent) == ["lonely (2)"])
        #expect(link("lonely (2)/lonely") == "neighbour")
    }

    @Test func somethingElseNamedZipIsRefused() async throws {
        defer { tmp.remove() }
        let archive = try file("fake.zip", "not an archive at all")

        let result = await Answers().run(.extract(archive))

        #expect(result.errors.count == 1)
        #expect(tree(tmp.url) == ["fake.zip"])
    }

    @Test(arguments: [ArchiveService.ditto, ArchiveService.bsdtar])
    func cancellingLeavesNothingBehind(tool: String) async throws {
        defer { tmp.remove() }
        let source = try sample(in: "in")
        if tool == ArchiveService.bsdtar { _ = await Answers().run(.compress([source], format: .zip)) }
        let operation: FileOperation = tool == ArchiveService.ditto
            ? .compress([source, try file("in/other")], format: .zip)
            : .extract(at("in/My földer ☃.zip"))
        let before = tree(tmp.url)
        var hooks = EngineHooks()
        hooks.didPollArchiveTool = { running, cancel in if running == tool { cancel() } }

        let result = await Answers().run(operation, on: FileOperationQueue(allowClone: true, hooks: hooks))

        #expect(result.cancelled)
        #expect(result.created.isEmpty)
        #expect(result.undo == nil)
        #expect(tree(tmp.url) == before)
    }

    @Test func cancelTerminatesARunningTool() throws {
        defer { tmp.remove() }
        let log = at("log").plainPath
        let started = ContinuousClock.now
        var polls = 0
        #expect(throws: CancellationError.self) {
            try ArchiveService.run(
                "/bin/sleep", ["30"], output: log, errors: log, isCancelled: { polls > 2 }, poll: { polls += 1 }
            )
        }
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func progressIsIndeterminateUntilDone() async throws {
        defer { tmp.remove() }
        let source = try file("a.txt", "12345")
        let handle = await Answers().start(.compress([source], format: .zip), on: FileOperationQueue())
        _ = await handle.result

        var last: OperationProgress?
        for await progress in handle.progress { last = progress }

        #expect(last?.totalBytes == 5)
        #expect(last?.completedBytes == 5)
        #expect(last?.isIndeterminate == false)
    }

    @Test func undoTrashesTheArchiveAndRedoMakesItAgain() async throws {
        let tag = String(UUID().uuidString.prefix(8))
        let source = try file("\(tag).txt", "hello")
        let queue = FileOperationQueue()
        let journal = UndoJournal()
        var results: [OperationResult] = []
        defer {
            results.forEach { $0.removeTrashed() }
            tmp.remove()
        }

        results.append(await journal.perform(
            .compress([source], format: .zip), using: queue,
            conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
        ))
        #expect(await journal.undoTitle == "Undo Compress")
        if let undone = await journal.undo(using: queue) { results.append(undone) }
        #expect(!at("\(tag).zip").exists)
        if let redone = await journal.redo(
            using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
        ) { results.append(redone) }
        #expect(at("\(tag).zip").exists)
    }
}
