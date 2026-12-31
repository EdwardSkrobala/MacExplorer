import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

/// What may never be trashed. The Trash is replaced by a spy, so that a rule that fails removes
/// nothing, and the home folder is a made-up one.
@Suite struct SystemItemTests {
    /// Records what would have gone to the Trash, and refuses it.
    private final class Spy: Sendable {
        private let asked = Mutex<[String]>([])
        var paths: [String] { asked.withLock { $0 } }

        func queue(home: URL, user: uid_t? = nil) -> FileOperationQueue {
            var hooks = EngineHooks()
            hooks.home = home.plainPath
            hooks.user = user
            hooks.trashItem = { url in
                self.asked.withLock { $0.append(url.plainPath) }
                throw CocoaError(.userCancelled)
            }
            return FileOperationQueue(allowClone: true, hooks: hooks)
        }
    }

    private func homeFolder(in tmp: TempDir) throws -> URL {
        try tmp.dir("users")
        let home = try tmp.dir("users/me")
        for name in ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
                     "Applications", "Projects"] {
            try tmp.dir("users/me/\(name)")
        }
        return home
    }

    @Test func aStandardFolderIsNotEmptiedByAMerge() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let home = try homeFolder(in: tmp)
        let documents = home.appending(path: "Documents", directoryHint: .isDirectory)
        try write("x", to: documents.appending(path: "x"))
        let target = try tmp.dir("target")
        let answers = Answers()

        let result = await answers.run(
            .mergeInto(source: documents, target: target), on: Spy().queue(home: home)
        )

        #expect(answers.errors.count == 1)
        #expect(result.undo == nil)
        #expect(tree(documents) == ["x"])
        #expect(tree(target) == [])
    }

    @Test(arguments: [false, true])
    func theHomeFolderAndItsStandardFoldersStay(permanently: Bool) async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let home = try homeFolder(in: tmp)
        let names = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
                     "Applications"]
        try write("x", to: home.appending(path: "Documents/x"))
        // The home itself, what holds it, its folders, and one of those in another spelling.
        let items = [home, home.deletingLastPathComponent(), URL(filePath: home.plainPath + "/documents")]
            + names.map { home.appending(path: $0) }
        let present = items.filter(\.exists)
        let before = tree(tmp.url)
        let spy = Spy()

        for item in present {
            let operation: FileOperation = permanently ? .deletePermanently([item]) : .trash([item])
            let result = await Answers().run(operation, on: spy.queue(home: home))
            #expect(result.errors.count == 1, "\(item.path)")
            #expect(result.undo == nil)
        }

        #expect(spy.paths.isEmpty)
        #expect(tree(tmp.url) == before)
    }

    @Test func ordinaryItemsInTheHomeFolderReachTheTrash() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let home = try homeFolder(in: tmp)
        let file = home.appending(path: "Documents/file")
        try write("x", to: file)
        let spy = Spy()

        _ = await Answers().run(.trash([file, home.appending(path: "Projects")]), on: spy.queue(home: home))

        #expect(spy.paths == [file.plainPath, home.appending(path: "Projects").plainPath])
    }

    @Test func whatOthersOwnStays() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("mine")
        let spy = Spy()

        // Root's, by the real rule; then the user's own, taken for someone else's.
        let system = await Answers().run(.trash([URL(filePath: "/usr/bin/true")]), on: spy.queue(home: tmp.url))
        let other = await Answers().run(.trash([file]), on: spy.queue(home: tmp.url, user: getuid() + 1))

        #expect(system.errors.count == 1)
        #expect(other.errors.map(\.message) == ["\u{201C}mine\u{201D} belongs to another user and can\u{2019}t be removed."])
        #expect(spy.paths.isEmpty)
    }

    /// By the rule alone: these are never handed to an operation.
    @Test func systemFoldersAreKnownInAnySpelling() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let protection = FileSystem.Protection(home: tmp.url.plainPath, user: getuid())
        for path in [
            "/", "/Applications", "/System", "/Library", "/Users", "/usr", "/bin", "/sbin", "/private", "/opt",
            "/Volumes", "/cores", "/etc", "/var", "/tmp", "/private/tmp", "/System/Volumes/Data",
            "/System/Volumes/Data/Applications", "/System/Volumes/Data/Users",
        ] {
            guard let info = FileSystem.info(path) else { continue }
            #expect(protection.objection(to: path, info)?.contains("part of the system") == true, "\(path)")
        }
    }

    /// A Trash that copied, or did nothing, has not taken the item.
    @Test func anItemStillThereWasNotTrashed() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("file")
        let elsewhere = try tmp.file("copy")
        var hooks = EngineHooks()
        hooks.trashItem = { _ in elsewhere }

        let result = await Answers().run(.trash([file]), on: FileOperationQueue(allowClone: true, hooks: hooks))

        #expect(result.errors.count == 1)
        #expect(result.undo == nil)
        #expect(file.exists)
    }
}
