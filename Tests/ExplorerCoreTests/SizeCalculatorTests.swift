import Foundation
import Testing
import os
@testable import ExplorerCore

@Suite struct SizeCalculatorTests {
    @Test func sumsFilesAndNestedFolders() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let a = try tmp.file("a", bytes: 10)
        let b = try tmp.file("b", bytes: 20)
        let folder = try tmp.dir("folder")
        try tmp.dir("folder/Inner.app")
        try tmp.file("folder/Inner.app/c", bytes: 5)

        #expect(try await SizeCalculator.totalSize(of: [a, b, folder]) == 35)
    }

    /// A link counts as itself, never as what it points at.
    @Test func symlinkNotFollowed() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("big")
        try tmp.file("big/data", bytes: 10_000)
        let folder = try tmp.dir("folder")
        try tmp.file("folder/a", bytes: 10)
        try tmp.symlink("folder/toFolder", to: "../big")
        let link = try tmp.symlink("toFile", to: "big/data")

        // The sizes of the two links are the lengths of their targets.
        let expected = Int64(10 + "../big".utf8.count + "big/data".utf8.count)
        #expect(try await SizeCalculator.totalSize(of: [folder, link]) == expected)
    }

    @Test func unreadableSubfolderSkipped() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.file("a", bytes: 10)
        let locked = try tmp.dir("locked")
        try tmp.file("locked/hidden", bytes: 100)
        let path = locked.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }

        #expect(try await SizeCalculator.totalSize(of: [tmp.url]) == 10)
    }

    /// Another volume mounted inside a folder is not part of it.
    @Test func mountPointsNotCrossed() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")
        try tmp.file("folder/a", bytes: 10)
        let mountPoint = try tmp.dir("folder/mounted").path(percentEncoded: false)
        let image = tmp.url.appending(path: "image.dmg").path(percentEncoded: false)
        try hdiutil("create", "-size", "1m", "-fs", "HFS+", "-volname", "SizeTest", image)
        try hdiutil("attach", "-nobrowse", "-mountpoint", mountPoint, image)
        defer { try? hdiutil("detach", "-force", mountPoint) }
        try Data(count: 1000).write(to: URL(filePath: mountPoint).appending(path: "other"))

        #expect(try await SizeCalculator.totalSize(of: [folder]) == 10)
    }

    @Test func cancellationStopsQuickly() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        for d in 0..<10 {
            try tmp.dir("d\(d)")
            for f in 0..<100 { try tmp.file("d\(d)/f\(f)") }
        }
        let folder = tmp.url
        let visited = OSAllocatedUnfairLock(initialState: 0)

        // Cancelled at the first entry, the walk must not get through the other thousand.
        let sum = Task {
            try await SizeCalculator.totalSize(of: [folder]) {
                visited.withLock { $0 += 1 }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }

        await #expect(throws: CancellationError.self) { try await sum.value }
        #expect(visited.withLock { $0 } <= 256)
    }

    private func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
}
