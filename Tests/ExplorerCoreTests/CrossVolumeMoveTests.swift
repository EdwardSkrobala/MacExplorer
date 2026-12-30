import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

private let hdiutilPath = "/usr/bin/hdiutil"

/// A small APFS disk image, mounted at `url` until `remove()`.
private struct DiskImage {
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
