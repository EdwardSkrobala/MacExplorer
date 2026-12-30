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

    private struct Entry {
        var name: [UInt8]
        var data: String
        var isLink = false
        var badChecksum = false
    }

    /// An uncompressed zip with names stored byte for byte, without the UTF-8 flag.
    private func rawZip(_ entries: [Entry], to url: URL) throws {
        func le(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(value >> (8 * $0) & 0xFF) } }
        func crc(_ data: [UInt8]) -> Int {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in data {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = crc & 1 == 1 ? crc >> 1 ^ 0xEDB8_8320 : crc >> 1 }
            }
            return Int(~crc)
        }
        var files: [UInt8] = []
        var directory: [UInt8] = []
        for entry in entries {
            let data = [UInt8](entry.data.utf8)
            let offset = files.count
            // Version, flags, method, time, date, checksum, both sizes, name and extra lengths.
            let common = le(20, 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(33, 2) + le(crc(data) ^ (entry.badChecksum ? 1 : 0), 4)
                + le(data.count, 4) + le(data.count, 4) + le(entry.name.count, 2) + le(0, 2)
            files += le(0x0403_4B50, 4) + common + entry.name + data
            let mode = entry.isLink ? 0o120755 : 0o100644
            directory += le(0x0201_4B50, 4) + le(0x0314, 2) + common + le(0, 2) + le(0, 2) + le(0, 2)
                + le(mode << 16, 4) + le(offset, 4) + entry.name
        }
        let end = le(0x0605_4B50, 4) + le(0, 4) + le(entries.count, 2) + le(entries.count, 2)
            + le(directory.count, 4) + le(files.count, 4) + le(0, 2)
        try Data(files + directory + end).write(to: url)
    }

    /// "привет.txt" as older Windows tools store it.
    private let cp866: [UInt8] = [0xAF, 0xE0, 0xA8, 0xA2, 0xA5, 0xE2] + Array(".txt".utf8)

    @Test func aZipWithCodePageNamesExtracts() async throws {
        defer { tmp.remove() }
        let out = try dir("out")
        try rawZip(
            [Entry(name: Array("ok.txt".utf8), data: "ok"), Entry(name: cp866, data: "hi")],
            to: at("out/old.zip")
        )

        let result = await Answers().run(.extract(at("out/old.zip")))

        #expect(result.errors.isEmpty)
        #expect(result.created.map(\.plainPath) == [at("out/old").plainPath])
        let names = try FileManager.default.contentsOfDirectory(atPath: at("out/old").plainPath)
        #expect(names.count == 2)
        // Read as CP437, the code page the zip format stands for.
        #expect(Set(names) == ["ok.txt", "\u{BB}\u{3B1}\u{BF}\u{F3}\u{D1}\u{393}.txt"])
        #expect(Set(names.compactMap { at("out/old/\($0)").text }) == ["ok", "hi"])
        #expect(leftovers(out).isEmpty)
    }

    @Test(arguments: [false, true])
    func aCodePageZipWithABadChecksumDeliversNothing(onTheCodePageMember: Bool) async throws {
        defer { tmp.remove() }
        let out = try dir("out")
        try rawZip(
            [
                Entry(name: Array("ok.txt".utf8), data: "ok", badChecksum: !onTheCodePageMember),
                Entry(name: cp866, data: "hi", badChecksum: onTheCodePageMember),
            ],
            to: at("out/bad.zip")
        )

        let result = await Answers().run(.extract(at("out/bad.zip")))

        #expect(result.errors.count == 1)
        #expect(result.created.isEmpty)
        #expect(tree(out) == ["bad.zip"])
    }

    @Test func onlyEncodingComplaintsAllowTheRetry() {
        defer { tmp.remove() }
        let encoding = "a: Can't create 'a': Illegal byte sequence\n"
        let delayed = "bsdtar: Error exit delayed from previous errors.\n"
        #expect(ArchiveService.isOnlyNameEncodingTrouble(encoding + delayed))
        #expect(!ArchiveService.isOnlyNameEncodingTrouble(encoding + "b: ZIP bad CRC: 0x1 should be 0x2\n" + delayed))
        #expect(!ArchiveService.isOnlyNameEncodingTrouble("Illegal byte sequence: Truncated input\n" + delayed))
        #expect(!ArchiveService.isOnlyNameEncodingTrouble(delayed))
    }

    /// A folder the archive has no business in: beside the destination, with a file in it that
    /// the archive's link would have overwritten.
    private func victim() throws -> (state: () -> [String], path: String) {
        let folder = try dir("victim")
        let kept = try file("victim/evil.txt", "keep")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: kept.plainPath
        )
        let root = tmp.url
        let state = {
            let modified = try? FileManager.default.attributesOfItem(atPath: kept.plainPath)[.modificationDate]
            return tree(root) + [kept.text ?? "", "\(modified as? Date ?? .distantPast)"]
        }
        return (state, folder.plainPath)
    }

    /// A link out of the archive and then a file through it. The relative target leads from the
    /// staging folder to the victim.
    @Test(arguments: [false, true], [false, true])
    func aZipCannotWriteThroughItsOwnLink(codePageName: Bool, absolute: Bool) async throws {
        defer { tmp.remove() }
        let out = try dir("out")
        let victim = try victim()
        var entries = [
            Entry(name: Array("x".utf8), data: absolute ? victim.path : "../../../victim", isLink: true),
            Entry(name: Array("x/evil.txt".utf8), data: "evil"),
        ]
        if codePageName { entries.insert(Entry(name: cp866, data: "hi"), at: 0) }
        try rawZip(entries, to: at("out/bad.zip"))
        let before = victim.state()

        let result = await Answers().run(.extract(at("out/bad.zip")))

        #expect(result.errors.count == 1)
        #expect(result.created.isEmpty)
        #expect(tree(out) == ["bad.zip"])
        #expect(victim.state() == before)
    }

    @Test(arguments: [false, true])
    func aSevenZipCannotWriteThroughItsOwnLink(absolute: Bool) async throws {
        defer { tmp.remove() }
        let out = try dir("out")
        let victim = try victim()
        try tmp.symlink("link", to: absolute ? victim.path : "../../../victim")
        try file("payload", "evil")
        try tool(ArchiveService.bsdtar, [
            "-c", "--format", "7zip", "-s", ",^link$,x,", "-s", ",^payload$,x/evil.txt,",
            "-f", at("out/bad.7z").plainPath, "-C", tmp.url.plainPath, "link", "payload",
        ])
        let before = victim.state()

        let result = await Answers().run(.extract(at("out/bad.7z")))

        #expect(result.errors.count == 1)
        #expect(result.created.isEmpty)
        #expect(tree(out) == ["bad.7z"])
        #expect(victim.state() == before)
    }

    /// Targets of the link "d/l", beside the folder U+0301, the folder "é" and, in it, "up" -> "..".
    @Test(arguments: [
        ("../\u{301}/../../secret", false),
        ("../\u{301}/../d", true),
        ("..\u{301}/x", true),
        ("/\u{301}etc", false),
        ("../\u{E9}/up/../secret", false),
        ("../e\u{301}/up/../secret", false),
        ("../\u{E9}/up/d", true),
        ("../e\u{301}/up/d", true),
    ])
    func containmentFollowsTheBytes(target: String, inside: Bool) throws {
        defer { tmp.remove() }
        let root = try dir("root")
        try dir("root/d")
        try dir("root/\u{301}")
        try dir("root/\u{E9}")
        try tmp.symlink("root/\u{E9}/up", to: "..")
        try tmp.symlink("root/d/l", to: target)

        #expect(ArchiveService.staysInside(root.plainPath + "/d/l", root: root.plainPath) == inside)
    }

    @Test func aLinkHidingItsWayOutBehindACombiningMarkIsRejected() async throws {
        defer { tmp.remove() }
        let folders = [try dir("in/d"), try dir("in/\u{301}")]
        try tmp.symlink("in/d/l", to: "../\u{301}/../../secret")
        _ = await Answers().run(.compress(folders, format: .zip))
        let out = try dir("out")
        try FileManager.default.moveItem(at: at("in/Archive.zip"), to: at("out/a.zip"))

        let result = await Answers().run(.extract(at("out/a.zip")))

        #expect(result.errors.first?.message.contains("points outside") == true)
        #expect(tree(out) == ["a.zip"])
    }

    @Test func aTarDisguisedByItsFirstNameIsRefused() async throws {
        defer { tmp.remove() }
        let name = "PK\u{3}\u{4}first"
        try file("in/\(name)")
        let out = try dir("out")
        try tool(ArchiveService.bsdtar, [
            "-c", "--format", "ustar", "-f", at("out/tar.zip").plainPath, "-C", at("in").plainPath, name,
        ])

        let result = await Answers().run(.extract(at("out/tar.zip")))

        #expect(result.errors.first?.message.contains("not a zip or 7z") == true)
        #expect(tree(out) == ["tar.zip"])
    }

    @Test func aReadOnlyTopFolderIsStillDelivered() async throws {
        let source = try dir("in/locked")
        try file("in/locked/a", "a")
        #expect(chmod(source.plainPath, 0o555) == 0)
        defer {
            chmod(source.plainPath, 0o755)
            chmod(at("in/locked (2)").plainPath, 0o755)
            tmp.remove()
        }
        _ = await Answers().run(.compress([source], format: .zip))

        let result = await Answers().run(.extract(at("in/locked.zip")))

        #expect(result.errors.isEmpty)
        #expect(at("in/locked (2)/a").text == "a")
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
