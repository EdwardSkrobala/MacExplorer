import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

private let hdiutilPath = "/usr/bin/hdiutil"

/// A small APFS disk image, mounted at `url` until `remove()`.
struct DiskImage {
    let tmp: TempDir
    let url: URL

    init() throws {
        tmp = try TempDir()
        url = try tmp.dir("volume")
        let image = tmp.url.appending(path: "image.dmg").plainPath
        do {
            try Self.hdiutil("create", "-size", "64m", "-fs", "APFS", "-volname", "OpsTest", image)
            try Self.hdiutil("attach", "-nobrowse", "-mountpoint", url.plainPath, image)
        } catch {
            tmp.remove()
            throw error
        }
    }

    func remove() {
        do {
            try Self.hdiutil("detach", "-force", url.plainPath)
            tmp.remove()
        } catch {
            Issue.record("could not detach \(url.plainPath)")
        }
    }

    private static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: hdiutilPath)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "hdiutil \(arguments.first ?? "")")
    }
}

@Suite(.serialized, .enabled(if: FileManager.default.isExecutableFile(atPath: hdiutilPath), "no hdiutil"))
struct CrossVolumeMoveTests {
    private func names(_ count: Int) -> [String] { (0..<count).map { String(format: "%02d", $0) } }

    @Test func olderGroupsSurviveAMoveUndoneAcrossVolumes() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let tmp = try TempDir()
        defer { tmp.remove() }
        let journal = UndoJournal()
        let queue = FileOperationQueue()
        let file = try tmp.file("a", bytes: 10)
        let renamed = tmp.url.appending(path: "b")
        for operation in [FileOperation.rename(file, to: "b"), .move([renamed], to: disk.url)] {
            _ = await journal.perform(
                operation, using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
            )
        }

        // Undoing the move makes a new file, which the rename's undo must still accept.
        #expect(await journal.undo(using: queue)?.errors.map(\.message) == [])
        #expect(await journal.undo(using: queue)?.errors.map(\.message) == [])
        #expect(file.exists)
    }

    @Test(arguments: [false, true])
    func cancelAfterSomeFilesMovedExactlyThose(asFolder: Bool) async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")
        for name in names(50) { try tmp.file("folder/\(name)", bytes: 4096) }
        let sources = asFolder ? [folder] : names(50).map { folder.appending(path: $0) }
        let count = Atomic<Int>(0)
        let queue = FileOperationQueue(allowClone: true, hooks: EngineHooks(didTransferItem: { _, cancel in
            if count.add(1, ordering: .relaxed).newValue == 7 { cancel() }
        }))

        let result = await Answers().run(.move(sources, to: disk.url), on: queue)

        #expect(result.cancelled)
        #expect(result.errors.isEmpty)
        let moved = asFolder ? disk.url.appending(path: "folder") : disk.url
        #expect(tree(folder) == Array(names(50).dropFirst(7)))
        #expect(tree(moved).filter { !$0.hasPrefix(".") } == names(7))
        for name in names(7) {
            #expect(FileSystem.info(moved.appending(path: name).plainPath)?.st_size == 4096)
        }
        let back = (result.undo?.steps ?? []).compactMap { step -> String? in
            if case let .moveBack(_, to) = step { to.lastPathComponent } else { nil }
        }
        #expect(back == names(7))
        #expect(result.undo?.steps.count == (asFolder ? 8 : 7))
    }

    @Test func wholeMoveKeepsMetadataAndIsOneUndoStep() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")
        try tmp.dir("folder/sub")
        try tmp.file("folder/sub/a", bytes: 10)
        try tmp.dir("folder/Tool.app")
        try tmp.file("folder/Tool.app/b", bytes: 20)
        try tmp.symlink("folder/link", to: "sub/a")
        #expect(setxattr(folder.appending(path: "sub/a").plainPath, "test.attr", "v", 1, 0, 0) == 0)
        let expected = tree(folder)

        let result = await Answers().run(.move([folder], to: disk.url))

        let moved = disk.url.appending(path: "folder")
        #expect(result.errors.isEmpty)
        #expect(!folder.exists)
        #expect(tree(moved) == expected)
        #expect(getxattr(moved.appending(path: "sub/a").plainPath, "test.attr", nil, 0, 0, 0) == 1)
        #expect(result.undo?.steps.count == 1)
    }

    @Test func undoAndRedoOfAMoveAcrossVolumes() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")
        try tmp.dir("folder/sub")
        try tmp.file("folder/sub/a", bytes: 10)
        let expected = tree(folder)
        let queue = FileOperationQueue()
        let journal = UndoJournal()
        let operation = FileOperation.move([folder], to: disk.url)
        await journal.perform(
            operation, using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
        )
        let moved = disk.url.appending(path: "folder")

        let undone = await journal.undo(using: queue)

        #expect(undone?.errors.isEmpty == true)
        #expect(!moved.exists)
        #expect(tree(folder) == expected)

        let redone = await journal.redo(using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) })

        #expect(redone?.errors.isEmpty == true)
        #expect(!folder.exists)
        #expect(tree(moved) == expected)
    }

    @Test func aPackagePartlyRemovedDuringUndoIsReported() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")
        try tmp.dir("folder/Tool.app")
        try tmp.file("folder/Tool.app/b", bytes: 20)
        let moved = disk.url.appending(path: "folder")
        let locked = moved.appending(path: "Tool.app/b").plainPath
        defer { chflags(locked, 0) }
        let queue = FileOperationQueue(allowClone: true, hooks: EngineHooks(willRemovePackage: { source in
            if source.plainPath.hasPrefix(moved.plainPath) { chflags(locked, UInt32(UF_IMMUTABLE)) }
        }))
        let journal = UndoJournal()
        await journal.perform(
            .move([folder], to: disk.url), using: queue,
            conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
        )

        let undone = await journal.undo(using: queue)

        #expect(undone?.errors.count == 1)
        #expect(tree(folder) == ["Tool.app", "Tool.app/b"])
        #expect(FileSystem.info(locked) != nil)
        #expect(await !journal.canRedo)
    }

    @Test func cancelMidFileKeepsTheSource() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let tmp = try TempDir()
        defer { tmp.remove() }
        let source = try tmp.file("large", bytes: 16 << 20)
        let queue = FileOperationQueue(allowClone: true, hooks: EngineHooks(didCopyChunk: { _, cancel in cancel() }))

        let result = await Answers().run(.move([source], to: disk.url), on: queue)

        #expect(result.cancelled)
        #expect(result.undo == nil)
        #expect(FileSystem.info(source.plainPath)?.st_size == 16 << 20)
        #expect(tree(disk.url).filter { !$0.hasPrefix(".") }.isEmpty)
        #expect(!tree(disk.url).contains { $0.hasSuffix(".partial") })
    }

    @Test func aLockedSourceStaysAndIsNotCopied() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")
        let locked = try tmp.file("folder/locked", bytes: 1)
        try tmp.file("folder/open", bytes: 1)
        chflags(locked.plainPath, UInt32(UF_IMMUTABLE))
        defer { chflags(locked.plainPath, 0) }
        let answers = Answers()

        _ = await answers.run(.move([folder], to: disk.url))

        #expect(answers.errors.count == 1)
        #expect(tree(folder) == ["locked"])
        #expect(tree(disk.url.appending(path: "folder")) == ["open"])
    }

    /// A folder holding `folder/Tool.app` with two files.
    private func package() throws -> (tmp: TempDir, folder: URL, app: URL) {
        let tmp = try TempDir()
        let folder = try tmp.dir("folder")
        let app = try tmp.dir("folder/Tool.app")
        try tmp.file("folder/Tool.app/a", bytes: 10)
        try tmp.file("folder/Tool.app/b", bytes: 10)
        return (tmp, folder, app)
    }

    @Test(arguments: [false, true])
    func aPackageWithALockedFileIsNotTouched(readOnlyFolder: Bool) async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let (tmp, _, app) = try package()
        defer { tmp.remove() }
        try tmp.dir("folder/Tool.app/sub")
        let locked = try tmp.file("folder/Tool.app/sub/z", bytes: 1)
        let sub = locked.deletingLastPathComponent().plainPath
        if readOnlyFolder { chmod(sub, 0o555) } else { chflags(locked.plainPath, UInt32(UF_IMMUTABLE)) }
        defer {
            chmod(sub, 0o755)
            chflags(locked.plainPath, 0)
        }
        let answers = Answers()

        let result = await answers.run(.move([app], to: disk.url))

        #expect(answers.errors.count == 1)
        #expect(tree(app) == ["a", "b", "sub", "sub/z"])
        #expect(!disk.url.appending(path: "Tool.app").exists)
        #expect(result.undo == nil)
    }

    @Test(arguments: [false, true])
    func aPartlyRemovedPackageIsNeverTrashedByUndo(inFolder: Bool) async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let (tmp, folder, app) = try package()
        defer { tmp.remove() }
        let locked = app.appending(path: "b").plainPath
        defer { chflags(locked, 0) }
        let queue = FileOperationQueue(allowClone: true, hooks: EngineHooks(
            willRemovePackage: { _ in chflags(locked, UInt32(UF_IMMUTABLE)) }
        ))

        let result = await Answers().run(.move([inFolder ? folder : app], to: disk.url), on: queue)

        let copy = disk.url.appending(path: inFolder ? "folder/Tool.app" : "Tool.app")
        #expect(tree(copy) == ["a", "b"])
        #expect(app.appending(path: "b").exists)
        #expect(result.errors.count == 1)
        #expect(!(result.undo?.steps ?? []).contains { if case .trashCreated = $0 { true } else { false } })
        #expect(result.created.map(\.lastPathComponent) == [inFolder ? "folder" : "Tool.app"] + (inFolder ? ["Tool.app"] : []))
    }

    @Test(arguments: [false, true])
    func aSourceRewrittenDuringTheMoveIsKept(isPackage: Bool) async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let (tmp, _, app) = try package()
        defer { tmp.remove() }
        let file = app.appending(path: "a")
        let source = isPackage ? app : file
        let path = file.plainPath
        let queue = FileOperationQueue(allowClone: true, hooks: EngineHooks(didCopyForMove: { _ in
            // Same size, in place.
            let descriptor = open(path, O_WRONLY)
            _ = Darwin.write(descriptor, "new", 3)
            close(descriptor)
        }))
        let answers = Answers()

        let result = await answers.run(.move([source], to: disk.url), on: queue)

        #expect(answers.errors.count == 1)
        #expect(result.undo == nil)
        #expect(file.exists)
        #expect(!disk.url.appending(path: source.lastPathComponent).exists)
    }

    @Test func aVolumeRootStaysWhereverItIsMounted() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let info = try #require(FileSystem.info(disk.url.plainPath))
        let protection = FileSystem.Protection(home: disk.tmp.url.appending(path: "home").plainPath, user: getuid())
        #expect(protection.objection(to: disk.url.plainPath, info) != nil)
    }

    /// Without a Trash on the item's own volume there is no rename into one, so nothing is tried.
    @Test func aVolumeWithAnUnusableTrashKeepsItsItems() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        try write("in the way", to: disk.url.appending(path: ".Trashes"))
        let item = disk.url.appending(path: "item")
        try write("x", to: item)
        var hooks = EngineHooks()
        hooks.trashItem = { url in
            Issue.record("asked to trash \(url.path)")
            throw CocoaError(.userCancelled)
        }

        let result = await Answers().run(.trash([item]), on: FileOperationQueue(allowClone: true, hooks: hooks))

        #expect(result.errors.map(\.message) == ["\u{201C}item\u{201D} can\u{2019}t be moved to the Trash from this volume."])
        #expect(result.undo == nil)
        #expect(item.text == "x")
    }

    @Test func deleteDoesNotCrossAMountPoint() async throws {
        let disk = try DiskImage()
        defer { disk.remove() }
        let other = disk.url.appending(path: "precious")
        try write("p", to: other)
        let answers = Answers()

        _ = await answers.run(.deletePermanently([disk.tmp.url.appending(path: "volume")]))

        #expect(answers.errors.count == 1)
        #expect(other.exists)
    }
}
