import Foundation
import Testing
@testable import ExplorerCore

@Suite struct TagStoreTests {
    private let red = FileTag.standard[0]
    private let work = FileTag(name: "Work", color: .green)

    private func run(_ changes: [TagChange], _ journal: UndoJournal, _ queue: FileOperationQueue) async
        -> OperationResult {
        await journal.perform(
            .setTags(changes), using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) })
    }

    @Test func writesWhatFinderReadsAndUndoRestores() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        var file = try tmp.file("a")
        let journal = UndoJournal(), queue = FileOperationQueue()
        let before = TagStore.snapshot(file.lexicalPath)

        _ = await run([TagChange(url: file, tags: [work, red])], journal, queue)
        #expect(TagStore.tags(of: file) == [work, red])
        file.removeAllCachedResourceValues()
        #expect(try file.resourceValues(forKeys: [.tagNamesKey]).tagNames == ["Work", "Red"])

        _ = await journal.undo(using: queue)
        #expect(TagStore.snapshot(file.lexicalPath) == before)
        _ = await journal.redo(using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) })
        #expect(TagStore.tags(of: file) == [work, red])
    }

    @Test func lockedItemReportedOthersTagged() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let locked = try tmp.file("locked"), free = try tmp.file("free")
        #expect(chflags(locked.lexicalPath, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(locked.lexicalPath, 0) }
        let journal = UndoJournal(), queue = FileOperationQueue()

        let result = await run([locked, free].map { TagChange(url: $0, tags: [red]) }, journal, queue)
        #expect(result.errors.map(\.url.lastPathComponent) == ["locked"])
        #expect(TagStore.tags(of: free) == [red])
        _ = await journal.undo(using: queue)
        #expect(TagStore.tags(of: free) == [])
    }

    @Test func toggleAddsToThoseWithoutThenRemoves() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let a = try tmp.file("a"), b = try tmp.file("b")
        try TagStore.write([red], to: a.lexicalPath)
        let adds = await TagStore.changes(toggling: red, on: [a, b])
        #expect(adds == [TagChange(url: b, tags: [red])])
        try TagStore.write([red], to: b.lexicalPath)
        let removes = await TagStore.changes(toggling: red, on: [a, b])
        #expect(removes.map(\.tags) == [[], []])
        #expect(await TagStore.tags(of: [a, b]) == [a: [red], b: [red]])
    }
}
