import Foundation

/// The app's undo and redo stacks: one group for each operation that changed something.
///
/// Undo reverts a group's steps from last to first and stops at the first that fails. Such a group,
/// like a cancelled one, is left part undone: it is dropped, neither to be undone again nor redone,
/// and the result says what failed. Redo runs the original operation again.
///
/// One undo or redo runs at a time; while it does, another does nothing.
public actor UndoJournal {
    private struct Group {
        let operation: FileOperation
        let record: UndoRecord
    }

    private static let limit = 100

    private var undoable: [Group] = []
    private var redoable: [Group] = []
    private var isBusy = false
    /// How many new actions there have been, to see one arriving during an undo.
    private var pushes = 0

    public init() {}

    public var canUndo: Bool { !isBusy && !undoable.isEmpty }
    public var canRedo: Bool { !isBusy && !redoable.isEmpty }

    public var undoTitle: String? {
        canUndo ? undoable.last.map { "Undo \($0.record.title)" } : nil
    }

    public var redoTitle: String? {
        canRedo ? redoable.last.map { "Redo \($0.record.title)" } : nil
    }

    /// Takes the outcome of a new action: `record` is its `OperationResult.undo`. A nil record,
    /// as after a permanent delete, changes nothing.
    public func push(_ record: UndoRecord?, of operation: FileOperation) {
        guard let record else { return }
        pushes += 1
        redoable.removeAll()
        add(Group(operation: operation, record: record))
    }

    /// Nil if there is nothing to undo. `started` gets the handle, for progress and cancelling.
    /// The result's `undo` lists only what was put in the Trash; it is not to be pushed.
    public func undo(
        using queue: FileOperationQueue, started: (@Sendable (OperationHandle) -> Void)? = nil
    ) async -> OperationResult? {
        guard !isBusy, let group = undoable.popLast() else { return nil }
        isBusy = true
        defer { isBusy = false }
        let before = pushes
        let result = await finish(await queue.revert(group.record), started)
        if result.errors.isEmpty, !result.cancelled, pushes == before { redoable.append(group) }
        return result
    }

    /// Nil if there is nothing to redo. What the operation did this time becomes undoable.
    public func redo(
        using queue: FileOperationQueue, conflicts: @escaping ConflictResolver, errors: @escaping ErrorResolver,
        started: (@Sendable (OperationHandle) -> Void)? = nil
    ) async -> OperationResult? {
        guard !isBusy, let group = redoable.popLast() else { return nil }
        isBusy = true
        defer { isBusy = false }
        let handle = await queue.run(group.operation, conflicts: conflicts, errors: errors)
        let result = await finish(handle, started)
        if let record = result.undo { add(Group(operation: group.operation, record: record)) }
        return result
    }

    private func add(_ group: Group) {
        undoable.append(group)
        if undoable.count > Self.limit { undoable.removeFirst() }
    }

    private func finish(
        _ handle: OperationHandle, _ started: (@Sendable (OperationHandle) -> Void)?
    ) async -> OperationResult {
        started?(handle)
        return await withTaskCancellationHandler {
            await handle.result
        } onCancel: {
            handle.cancel()
        }
    }
}
