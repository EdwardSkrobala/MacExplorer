import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

private func item(
    _ name: String, directory: Bool = false, package: Bool = false, modified: Date? = nil, created: Date? = nil
) -> FileItem {
    FileItem(
        url: URL(filePath: "/nowhere/\(name)", directoryHint: directory || package ? .isDirectory : .notDirectory),
        name: name, isDirectory: directory, isPackage: package, isHidden: false, isSymlink: false,
        isBrokenSymlink: false, size: nil, dateModified: modified, dateCreated: created, kind: ""
    )
}

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

private func preview(
    _ items: [FileItem], _ mode: RenameMode, existing: Set<String>? = nil, caseInsensitive: Bool = true
) -> [RenamePreview] {
    RenamePlan.preview(
        items: items, mode: mode, existingNames: existing ?? Set(items.map(\.url.lastPathComponent)),
        caseInsensitive: caseInsensitive, now: day(2026, 12, 30)
    )
}

private func names(_ previews: [RenamePreview]) -> [String] { previews.map(\.newName) }
private func problems(_ previews: [RenamePreview]) -> [RenameProblem?] { previews.map(\.problem) }

struct RenamePlanTests {
    @Test func formatJoinsTextDateAndCounterInTableOrder() {
        let items = [item("z.jpg"), item("a.png"), item("m")]
        let counter = Counter(start: 9, digits: 3, position: .after)
        let result = preview(items, .format(text: "Trip", counter: counter, date: DateStamp(source: .today)))
        #expect(names(result) == ["Trip_2026-12-30_009.jpg", "Trip_2026-12-30_010.png", "Trip_2026-12-30_011"])
        #expect(problems(result) == [nil, nil, nil])
    }

    @Test func counterCanGoFirstAndEmptyPartsLeaveNoSeparator() {
        let before = Counter(start: 1, digits: 3, position: .before)
        #expect(names(preview([item("x.jpg")], .format(text: "Trip", counter: before, date: nil))) == ["001_Trip.jpg"])
        #expect(names(preview([item("x.jpg")], .format(text: "", counter: before, date: nil))) == ["001.jpg"])
        let stamp = DateStamp(source: .today, format: "yyyyMMdd")
        #expect(names(preview([item("x.jpg")], .format(text: "", counter: nil, date: stamp))) == ["20261230.jpg"])
    }

    @Test func dateComesFromEachItem() {
        let items = [
            item("a", modified: day(2020, 1, 2), created: day(2019, 3, 4)),
            item("b", modified: day(2021, 5, 6), created: day(2018, 7, 8)),
            item("c"),
        ]
        func stamped(_ source: DateStamp.Source) -> [String] {
            names(preview(items, .format(text: "f", counter: nil, date: DateStamp(source: source))))
        }
        #expect(stamped(.modified) == ["f_2020-01-02", "f_2021-05-06", "f"])
        #expect(stamped(.created) == ["f_2019-03-04", "f_2018-07-08", "f"])
    }

    @Test func extensionsAreKept() {
        let items = [
            item("v1.2", directory: true), item("Tool.app", package: true), item(".profile"), item("a.tar.gz"),
        ]
        let result = preview(items, .add(text: "-x", position: .after))
        #expect(names(result) == ["v1.2-x", "Tool-x.app", ".profile-x", "a.tar-x.gz"])
        #expect(names(preview([item("a.txt")], .add(text: "x-", position: .before))) == ["x-a.txt"])
    }

    @Test func replaceLeavesTheExtensionAndHonoursCase() {
        let items = [item("Txt txt.txt")]
        #expect(names(preview(items, .replace(find: "txt", with: "n", caseSensitive: true))) == ["Txt n.txt"])
        #expect(names(preview(items, .replace(find: "txt", with: "n", caseSensitive: false))) == ["n n.txt"])
    }

    @Test func nameProblems() {
        #expect(problems(preview([item("a.txt")], .replace(find: "a", with: "", caseSensitive: true))) == [.empty])
        #expect(problems(preview([item("a.txt")], .format(text: "", counter: nil, date: nil))) == [.empty])
        for bad in [":", "/"] as [Character] {
            let result = preview([item("a")], .add(text: String(bad), position: .after))
            #expect(problems(result) == [.invalidCharacter(bad)])
        }
        let slashed = DateStamp(source: .today, format: "yyyy/MM")
        #expect(problems(preview([item("a")], .format(text: "d", counter: nil, date: slashed)))
            == [.invalidCharacter("/")])
        // A ":" already on disk is not the user's doing.
        #expect(problems(preview([item("a:b")], .add(text: "c", position: .after))) == [nil])
        // 252 + ".txt" is 256 bytes.
        let long = String(repeating: "é", count: 126)
        #expect(problems(preview([item("a.txt")], .format(text: long, counter: nil, date: nil))) == [.tooLong])
        #expect(problems(preview([item("a.txt")], .replace(find: "q", with: ":", caseSensitive: true)))
            == [.unchanged])
    }

    @Test func duplicatesAndExistingNames() {
        let two = [item("a.txt"), item("b.txt")]
        #expect(problems(preview(two, .format(text: "Same", counter: nil, date: nil)))
            == [.duplicateInBatch, .duplicateInBatch])
        let taken = preview([item("a.txt")], .format(text: "B", counter: nil, date: nil), existing: ["a.txt", "b.txt"])
        #expect(problems(taken) == [.existsInFolder])
        let sensitive = preview(
            [item("a.txt")], .format(text: "B", counter: nil, date: nil), existing: ["a.txt", "b.txt"],
            caseInsensitive: false
        )
        #expect(problems(sensitive) == [nil])
    }

    @Test func namesMovingAwayAreFreeAndCaseOnlyIsAllowed() {
        // "1" takes the name "2" gives up.
        let shifting = [item("1"), item("2")]
        let counter = Counter(start: 2, digits: 1, position: .after)
        #expect(problems(preview(shifting, .format(text: "", counter: counter, date: nil))) == [nil, nil])
        let swap = preview([item("2"), item("1")], .format(
            text: "", counter: Counter(start: 1, digits: 1, position: .after), date: nil
        ))
        #expect(names(swap) == ["1", "2"])
        #expect(problems(swap) == [nil, nil])
        #expect(problems(preview([item("a.txt")], .replace(find: "a", with: "A", caseSensitive: true))) == [nil])
    }

    @Test func anItemThatStaysKeepsItsNameTaken() {
        // "2" cannot become "3", which exists, so "1" cannot become "2".
        let items = [item("1"), item("2")]
        let counter = Counter(start: 2, digits: 1, position: .after)
        let result = preview(items, .format(text: "", counter: counter, date: nil), existing: ["1", "2", "3"])
        #expect(problems(result) == [.existsInFolder, .existsInFolder])
    }
}

struct RenameWarningTests {
    private func warnings(_ name: String, _ mode: RenameMode, directory: Bool = false) -> [RenameWarning] {
        let result = preview([item(name, directory: directory)], mode)
        #expect(result[0].problem == nil || result[0].problem == .unchanged)
        return result[0].warnings
    }

    @Test func aNewLeadingDotAndTrailingSpaceOrDotAreWarnedOf() {
        #expect(warnings("a.txt", .add(text: ".", position: .before)) == [.startsWithDot])
        #expect(warnings("a.txt", .add(text: " ", position: .after)) == [.trailingSpaceOrDot])
        #expect(warnings("a.txt", .add(text: ".", position: .after)) == [.trailingSpaceOrDot])
        #expect(warnings("d", .add(text: ".", position: .after), directory: true) == [.trailingSpaceOrDot])
        #expect(warnings("a", .format(text: ".x ", counter: nil, date: nil)) == [.startsWithDot, .trailingSpaceOrDot])
    }

    @Test func whatWasAlreadySoIsNotWarnedOf() {
        #expect(warnings(".profile", .add(text: "x", position: .after)) == [])
        #expect(warnings("a .txt", .add(text: "x", position: .before)) == [])
        #expect(warnings("a.txt", .add(text: "b", position: .after)) == [])
        #expect(warnings("a ", .replace(find: "q", with: "r", caseSensitive: true), directory: true) == [])
    }
}

/// Names are lower-case letters unless a test is about case.
struct BatchRenameTests {
    private let tmp: TempDir

    init() throws { tmp = try TempDir() }

    private func file(_ name: String) throws -> URL {
        let url = tmp.url.appending(path: name, directoryHint: .notDirectory)
        try write(name, to: url)
        return url
    }

    /// "name=original name" for each file.
    private func state() -> [String] {
        tree(tmp.url).map { "\($0)=\(tmp.url.appending(path: $0).text ?? "")" }
    }

    private func perform(
        _ renames: [(URL, String)], journal: UndoJournal, queue: FileOperationQueue = FileOperationQueue(),
        error: ErrorChoice = .skip
    ) async -> OperationResult {
        await journal.perform(
            .batchRename(renames), using: queue, conflicts: { _ in (.skip, false) }, errors: { _ in (error, false) }
        )
    }

    private func undoAndRedo(_ journal: UndoJournal, before: [String], after: [String]) async {
        #expect(await journal.undoTitle == "Undo Rename")
        let undone = await journal.undo(using: FileOperationQueue())
        #expect(undone?.errors.isEmpty == true)
        #expect(state() == before)
        let redone = await journal.redo(
            using: FileOperationQueue(), conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
        )
        #expect(redone?.errors.isEmpty == true)
        #expect(state() == after)
    }

    @Test func plain() async throws {
        defer { tmp.remove() }
        let renames = [(try file("a"), "x"), (try file("b"), "y")]
        let journal = UndoJournal()
        let before = state()
        let result = await perform(renames, journal: journal)
        #expect(result.errors.isEmpty)
        #expect(result.created.map(\.lastPathComponent) == ["x", "y"])
        #expect(state() == ["x=a", "y=b"])
        await undoAndRedo(journal, before: before, after: ["x=a", "y=b"])
    }

    @Test func swapAndRotationAndShift() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b"), c = try file("c")
        let journal = UndoJournal()
        let before = state()
        #expect(await perform([(a, "b"), (b, "c"), (c, "a")], journal: journal).errors.isEmpty)
        #expect(state() == ["a=c", "b=a", "c=b"])
        await undoAndRedo(journal, before: before, after: ["a=c", "b=a", "c=b"])

        #expect(await perform([(a, "b"), (b, "a")], journal: journal).errors.isEmpty)
        #expect(state() == ["a=a", "b=c", "c=b"])
        #expect(await perform([(a, "b"), (b, "d")], journal: journal).errors.isEmpty)
        #expect(state() == ["b=a", "c=b", "d=c"])
    }

    @Test func caseOnly() async throws {
        defer { tmp.remove() }
        let renames = [(try file("a.txt"), "A.txt"), (try file("b.txt"), "B.txt")]
        let journal = UndoJournal()
        let before = state()
        #expect(await perform(renames, journal: journal).errors.isEmpty)
        #expect(state() == ["A.txt=a.txt", "B.txt=b.txt"])
        await undoAndRedo(journal, before: before, after: ["A.txt=a.txt", "B.txt=b.txt"])
    }

    @Test(arguments: [false, true])
    func aFailureMidwayPutsEverythingBack(swapping: Bool) async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b"), c = try file("c")
        _ = try file("taken")
        let before = state()
        let journal = UndoJournal()
        // The last fails: its target belongs to no one in the batch.
        let renames = swapping ? [(a, "b"), (b, "a"), (c, "taken")] : [(a, "x"), (b, "y"), (c, "taken")]
        let result = await perform(renames, journal: journal)
        #expect(result.errors.map(\.url.lastPathComponent) == ["c"])
        #expect(result.undo == nil)
        #expect(result.created.isEmpty)
        #expect(state() == before)
        #expect(await !journal.canUndo)
    }

    @Test func aLockedItemStopsTheBatch() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b")
        lchflags(b.plainPath, UInt32(UF_IMMUTABLE))
        defer { lchflags(b.plainPath, 0) }
        let result = await perform([(a, "x"), (b, "y")], journal: UndoJournal())
        #expect(result.errors.map(\.url.lastPathComponent) == ["b"])
        #expect(state() == ["a=a", "b=b"])
    }

    @Test func retryRunsTheWholeBatchAgain() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b")
        let blocker = try file("y")
        let result = await UndoJournal().perform(
            .batchRename([(a, "x"), (b, "y")]), using: FileOperationQueue(), conflicts: { _ in (.skip, false) },
            errors: { _ in
                try? FileManager.default.removeItem(at: blocker)
                return (.retry, false)
            }
        )
        #expect(result.errors.isEmpty)
        #expect(state() == ["x=a", "y=b"])
    }

    @Test func cancellingPutsEverythingBack() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b")
        let queue = FileOperationQueue(allowClone: true, hooks: EngineHooks(didTransferItem: { _, cancel in cancel() }))
        let result = await perform([(a, "b"), (b, "a")], journal: UndoJournal(), queue: queue)
        #expect(result.cancelled)
        #expect(result.undo == nil)
        #expect(state() == ["a=a", "b=b"])
    }

    /// The folder's names after each single rename.
    private func watched(_ renames: [(URL, String)]) async -> (OperationResult, [[String]]) {
        let seen = Mutex([[String]]())
        let folder = tmp.url
        let hooks = EngineHooks(didTransferItem: { _, _ in seen.withLock { $0.append(tree(folder)) } })
        let result = await perform(renames, journal: UndoJournal(), queue: FileOperationQueue(allowClone: true, hooks: hooks))
        return (result, seen.withLock { $0 })
    }

    private func parked(_ names: [String]) -> [String] { names.filter { $0.contains(".renaming-") } }

    @Test func aShiftNeedsNoTemporaryName() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b")
        let (result, seen) = await watched([(a, "b"), (b, "d")])
        #expect(result.errors.isEmpty)
        #expect(seen == [["a", "d"], ["b", "d"]])
        #expect(state() == ["b=a", "d=b"])
    }

    @Test func aCaseOnlyChangeNeedsNoTemporaryName() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b")
        let (result, seen) = await watched([(a, "A"), (b, "c")])
        #expect(result.errors.isEmpty)
        #expect(seen == [["A", "b"], ["A", "c"]])
    }

    @Test func oneOfEachCycleIsParkedUnderAReadableName() async throws {
        defer { tmp.remove() }
        let a = try file("a.txt"), b = try file("b.txt"), c = try file("c"), d = try file("d"), e = try file("e")
        let (result, seen) = await watched([(a, "b.txt"), (b, "a.txt"), (c, "d"), (d, "c"), (e, "f")])
        #expect(result.errors.isEmpty)
        #expect(seen.count == 7)
        #expect(seen.allSatisfy { parked($0).count <= 1 && $0.count == 5 && !$0.contains { $0.hasPrefix(".") } })
        let temporaries = Set(seen.flatMap(parked))
        #expect(temporaries.count == 2)
        #expect(temporaries.allSatisfy { $0.wholeMatch(of: /(a\.txt|c)\.renaming-[0-9a-f]{6}/) != nil })
        #expect(state() == ["a.txt=b.txt", "b.txt=a.txt", "c=d", "d=c", "f=e"])
    }

    @Test func aLongNameIsTrimmedForItsTemporaryOne() async throws {
        defer { tmp.remove() }
        let long = String(repeating: "n", count: 251) + ".txt"
        let a = try file(long), b = try file("b")
        let (result, seen) = await watched([(a, "b"), (b, long)])
        #expect(result.errors.isEmpty)
        #expect(seen.flatMap(parked).allSatisfy { $0.utf8.count <= 255 && $0.contains(".txt.renaming-") })
    }

    @Test(arguments: [["x", "taken"], ["x", "x"]])
    func aTargetThatIsNotFreeStopsItBeforeAnyRename(targets: [String]) async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b")
        _ = try file("taken")
        let (result, seen) = await watched([(a, targets[0]), (b, targets[1])])
        #expect(result.errors.map(\.url.lastPathComponent) == ["b"])
        #expect(seen.isEmpty)
        #expect(state() == ["a=a", "b=b", "taken=taken"])
    }

    @Test func aFailureInACyclePutsEverythingBack() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b"), c = try file("c")
        lchflags(c.plainPath, UInt32(UF_IMMUTABLE))
        defer { lchflags(c.plainPath, 0) }
        let result = await perform([(a, "b"), (b, "a"), (c, "d")], journal: UndoJournal())
        #expect(result.errors.map(\.url.lastPathComponent) == ["c"])
        #expect(result.undo == nil)
        #expect(state() == ["a=a", "b=b", "c=c"])
    }

    @Test func whatCannotBePutBackIsRecorded() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b")
        lchflags(b.plainPath, UInt32(UF_IMMUTABLE))
        defer { lchflags(b.plainPath, 0) }
        // Something takes "a" as soon as it is free.
        let hooks = EngineHooks(didTransferItem: { source, _ in
            if source.lastPathComponent == "a" { try? write("new", to: a) }
        })
        let journal = UndoJournal()
        let result = await perform(
            [(a, "x"), (b, "y")], journal: journal, queue: FileOperationQueue(allowClone: true, hooks: hooks)
        )
        #expect(result.errors.map(\.url.lastPathComponent) == ["a"])
        #expect(result.undo?.steps == [.renameBack(
            from: tmp.url.appending(path: "x", directoryHint: .notDirectory),
            to: tmp.url.appending(path: "a", directoryHint: .notDirectory)
        )])
        #expect(state() == ["a=new", "b=b", "x=a"])
        #expect(await journal.redoTitle == nil)

        try FileManager.default.removeItem(at: a)
        #expect(await journal.undo(using: FileOperationQueue())?.errors.isEmpty == true)
        #expect(state() == ["a=a", "b=b"])
        #expect(await !journal.canRedo)
    }

    private func redo(_ journal: UndoJournal) async -> OperationResult? {
        await journal.redo(
            using: FileOperationQueue(), conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }
        )
    }

    @Test func undoSkipsWhatHasVanishedAndRedoRepeatsTheRest() async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        _ = await perform([(try file("a"), "x"), (try file("b"), "y"), (try file("c"), "z")], journal: journal)
        try FileManager.default.removeItem(at: tmp.url.appending(path: "y"))

        let undone = await journal.undo(using: FileOperationQueue())

        #expect(undone?.errors.map(\.url.lastPathComponent) == ["y"])
        #expect(undone?.cancelled == false)
        #expect(state() == ["a=a", "c=c"])
        #expect(await !journal.canUndo)
        #expect(await redo(journal)?.errors.isEmpty == true)
        #expect(state() == ["x=a", "z=c"])
        #expect(await journal.undo(using: FileOperationQueue())?.errors.isEmpty == true)
        #expect(state() == ["a=a", "c=c"])
    }

    @Test func anUndoThatSkipsEverythingLeavesNothingToRedo() async throws {
        defer { tmp.remove() }
        let journal = UndoJournal()
        _ = await perform([(try file("a"), "x")], journal: journal)
        try FileManager.default.removeItem(at: tmp.url.appending(path: "x"))
        #expect(await journal.undo(using: FileOperationQueue())?.errors.count == 1)
        #expect(await !journal.canUndo)
        #expect(await !journal.canRedo)
    }

    @Test func undoSkipsWhatsNameIsTakenAndWhatThatBlocks() async throws {
        defer { tmp.remove() }
        let a = try file("a"), b = try file("b"), c = try file("c")
        let journal = UndoJournal()
        // "b" goes back to where "a" then is, so "a" being stuck sticks "b" too.
        _ = await perform([(a, "d"), (b, "a"), (c, "e")], journal: journal)
        try write("x", to: tmp.url.appending(path: "b"))

        // "d" wants "a", which holds the old "b"; "a" wants "b", which is taken.
        let undone = await journal.undo(using: FileOperationQueue())

        #expect(undone?.errors.map(\.url.lastPathComponent).sorted() == ["a", "d"])
        #expect(state() == ["a=b", "b=x", "c=c", "d=a"])
        #expect(await redo(journal)?.errors.isEmpty == true)
        #expect(state() == ["a=b", "b=x", "d=a", "e=c"])
    }
}
