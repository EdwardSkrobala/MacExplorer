import Foundation

/// The app's undo and redo stacks: one group for each operation that changed something.
///
/// Undo reverts a group's steps from last to first and stops at the first that fails. Such a group,
/// like a cancelled one, is left part undone: it is dropped, neither to be undone again nor redone,
/// and the result says what failed. Renames are the exception: those that cannot be reverted are
/// reported and the rest reverted together, and redo then repeats only those.
///
/// Redo does again only what undo reverted: after a run that fell short it repeats the operation for
/// the items that were done, and where those cannot be told apart (a merge, a folder done in part)
/// the group can be undone but not redone.
///
/// Nothing is undone or redone while an operation started by `perform`, or another undo or redo,
/// is still running. Operations must therefore be started with `perform`, not on the queue.
public actor UndoJournal {
    private struct Group {
        let redo: FileOperation?
        let record: UndoRecord
    }

    private static let limit = 100

    private var undoable: [Group] = []
    private var redoable: [Group] = []
    private var isBusy = false
    /// Operations started and not yet recorded.
    private var running = 0
    /// How many new actions there have been, to see one arriving during an undo.
    private var pushes = 0

    public init() {}

    private var isIdle: Bool { !isBusy && running == 0 }

    public var canUndo: Bool { isIdle && !undoable.isEmpty }
    public var canRedo: Bool { isIdle && !redoable.isEmpty }

    public var undoTitle: String? {
        canUndo ? undoable.last.map { "Undo \($0.record.title)" } : nil
    }

    public var redoTitle: String? {
        canRedo ? redoable.last.map { "Redo \($0.record.title)" } : nil
    }

    /// Runs a new action and records what it did. `started` gets the handle, for progress and
    /// cancelling. A run that changes nothing reversible, such as a permanent delete, leaves the
    /// stacks as they are.
    @discardableResult
    public func perform(
        _ operation: FileOperation, using queue: FileOperationQueue,
        conflicts: @escaping ConflictResolver, errors: @escaping ErrorResolver,
        started: (@Sendable (OperationHandle) -> Void)? = nil
    ) async -> OperationResult {
        running += 1
        defer { running -= 1 }
        let result = await finish(await queue.run(operation, conflicts: conflicts, errors: errors), started)
        push(result.undo, redoing: result.redo)
        return result
    }

    /// Adds a new action's group. A nil record changes nothing.
    func push(_ record: UndoRecord?, redoing operation: FileOperation?) {
        guard let record else { return }
        pushes += 1
        redoable.removeAll()
        add(Group(redo: operation, record: record))
    }

    /// Nil if there is nothing to undo. `started` gets the handle, for progress and cancelling.
    /// The result's `undo` lists only what was put in the Trash; it is not to be pushed.
    public func undo(
        using queue: FileOperationQueue, started: (@Sendable (OperationHandle) -> Void)? = nil
    ) async -> OperationResult? {
        guard isIdle, let group = undoable.popLast() else { return nil }
        isBusy = true
        defer { isBusy = false }
        let before = pushes
        let result = await finish(await queue.revert(group.record), started)
        // A copy made in an item's place is that item as far as older groups are concerned.
        if !result.rebuilt.isEmpty {
            undoable = undoable.map {
                Group(redo: $0.redo, record: $0.record.forgettingIdentities(under: result.rebuilt))
            }
        }
        // Undoing renames skips what it cannot revert; only what it did is then to be redone.
        let redo = result.errors.isEmpty ? group.redo : result.redo
        if let redo, group.redo != nil, !result.cancelled, pushes == before {
            redoable.append(Group(redo: redo, record: group.record))
        }
        return result
    }

    /// Nil if there is nothing to redo. What the operation did this time becomes undoable.
    public func redo(
        using queue: FileOperationQueue, conflicts: @escaping ConflictResolver, errors: @escaping ErrorResolver,
        started: (@Sendable (OperationHandle) -> Void)? = nil
    ) async -> OperationResult? {
        guard isIdle, let group = redoable.last, let operation = group.redo else { return nil }
        redoable.removeLast()
        isBusy = true
        defer { isBusy = false }
        let handle = await queue.run(operation, conflicts: conflicts, errors: errors)
        let result = await finish(handle, started)
        if let record = result.undo { add(Group(redo: result.redo, record: record)) }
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
