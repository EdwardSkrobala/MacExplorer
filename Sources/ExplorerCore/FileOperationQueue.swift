import Foundation
import Synchronization

/// Runs file operations off the main thread. Operations run independently of each other.
public actor FileOperationQueue {
    private let allowClone: Bool
    private let hooks: EngineHooks
    private let executor = BlockingExecutor()

    public init() {
        self.init(allowClone: true)
    }

    /// For the UI checks: copies byte by byte, no faster than this, so that one lasts long enough
    /// to be watched and cancelled.
    public init(copyBytesPerSecondForTesting rate: Int) {
        let pace = CopyPace(rate: rate)
        self.init(allowClone: false, hooks: EngineHooks(didCopyChunk: { bytes, _ in pace.wait(after: bytes) }))
    }

    /// For tests.
    init(allowClone: Bool, hooks: EngineHooks = EngineHooks()) {
        self.allowClone = allowClone
        self.hooks = hooks
    }

    /// Internal: the app starts operations with `UndoJournal.perform`, which records them.
    func run(
        _ operation: FileOperation, conflicts: @escaping ConflictResolver, errors: @escaping ErrorResolver
    ) -> OperationHandle {
        start(conflicts: conflicts, errors: errors) { await $0.run(operation) }
    }

    /// Reverts what `record` describes, for `UndoJournal`. Nothing is asked: the first failure stops it.
    func revert(_ record: UndoRecord) -> OperationHandle {
        start(conflicts: { _ in (.skip, false) }, errors: { _ in (.cancel, false) }) { await $0.revert(record) }
    }

    private func start(
        conflicts: @escaping ConflictResolver, errors: @escaping ErrorResolver,
        work: @escaping @Sendable (FileOperationEngine) async -> OperationResult
    ) -> OperationHandle {
        let flag = CancelFlag()
        let (progress, continuation) = AsyncStream.makeStream(
            of: OperationProgress.self, bufferingPolicy: .bufferingNewest(1)
        )
        let allowClone = allowClone
        let hooks = hooks
        let task = Task(executorPreference: executor) { () -> OperationResult in
            let engine = FileOperationEngine(
                flag: flag, progress: continuation, conflicts: conflicts, errors: errors,
                allowClone: allowClone, hooks: hooks
            )
            defer { continuation.finish() }
            return await work(engine)
        }
        return OperationHandle(progress: progress, flag: flag, task: task)
    }
}

/// Points where tests step in, for instance to cancel at a known moment.
struct EngineHooks: Sendable {
    /// Bytes of the current file copied so far.
    var didCopyChunk: (@Sendable (_ bytes: Int64, _ cancel: () -> Void) -> Void)?
    /// A file, symlink or package has been transferred.
    var didTransferItem: (@Sendable (_ source: URL, _ cancel: () -> Void) -> Void)?
    /// A move across volumes has copied an item and not yet checked it against the source.
    var didCopyForMove: (@Sendable (_ source: URL) -> Void)?
    /// The checked copy of a package is in place and the source is about to be removed.
    var willRemovePackage: (@Sendable (_ source: URL) -> Void)?
    /// The incomplete copy of a cancelled folder has gone to the Trash.
    var didTrashPartialCopy: (@Sendable (_ trashURL: URL) -> Void)?
    /// An archive tool is running; called about every 20 ms.
    var didPollArchiveTool: (@Sendable (_ tool: String, _ cancel: () -> Void) -> Void)?
    /// Something is about to be put at `target`, which was free when last looked at.
    var willCommit: (@Sendable (_ target: String) -> Void)?
    /// Stands in for the rename of a move, and answers 0 or an error number.
    var renameIntoPlace: (@Sendable (_ source: String, _ target: String) -> Int32)?
    /// Makes every volume behave as one without a Trash.
    var hasNoTrash = false
    /// Stands in for `FileManager.trashItem`, and answers where the item went.
    var trashItem: (@Sendable (_ url: URL) throws -> URL)?
    /// The home folder and the user whose files may be removed; the real ones if nil.
    var home: String?
    var user: uid_t?
}

/// Holds a copy back to a rate.
private final class CopyPace: Sendable {
    private let rate: Int
    private let state = Mutex<(start: ContinuousClock.Instant, bytes: Int64)?>(nil)

    init(rate: Int) { self.rate = max(rate, 1) }

    /// `bytes` is how much of the current file is done; fewer than before means a new file.
    func wait(after bytes: Int64) {
        let start = state.withLock { state in
            let start = state.map { bytes >= $0.bytes ? $0.start : .now } ?? .now
            state = (start, bytes)
            return start
        }
        let due = start + .seconds(Double(bytes) / Double(rate))
        let wait = (due - .now) / .seconds(1)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
    }
}

/// Copies block their thread for long, which the cooperative pool is not made for.
private final class BlockingExecutor: TaskExecutor {
    private let queue = DispatchQueue(label: "FileOperationQueue", qos: .userInitiated, attributes: .concurrent)

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
