import Foundation

/// Runs file operations off the main thread. Operations run independently of each other.
public actor FileOperationQueue {
    private let allowClone: Bool
    private let hooks: EngineHooks
    private let executor = BlockingExecutor()

    public init() {
        self.init(allowClone: true)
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
    /// Makes every volume behave as one without a Trash.
    var hasNoTrash = false
    /// Stands in for `FileManager.trashItem`, and answers where the item went.
    var trashItem: (@Sendable (_ url: URL) throws -> URL)?
    /// The home folder and the user whose files may be removed; the real ones if nil.
    var home: String?
    var user: uid_t?
}

/// Copies block their thread for long, which the cooperative pool is not made for.
private final class BlockingExecutor: TaskExecutor {
    private let queue = DispatchQueue(label: "FileOperationQueue", qos: .userInitiated, attributes: .concurrent)

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
