import Foundation
import Synchronization

public enum FileOperation: Sendable {
    case copy([URL], to: URL)
    case move([URL], to: URL)
    case trash([URL])
    case deletePermanently([URL])
    /// `name` defaults to "New folder"; numbered if taken.
    case createFolder(in: URL, name: String?)
    /// `name` defaults to the template's name, or "New Text Document.txt"; numbered if taken.
    case createFile(in: URL, name: String?, template: URL?)
    case rename(URL, to: String)
    case duplicate([URL])
    /// Moves the contents of `source` into `target`, then trashes `source` if it was emptied.
    case mergeInto(source: URL, target: URL)
    /// Each item gets the new file name, all or none; names may be swapped among them.
    case batchRename([(URL, String)])
    /// One archive next to the first item: "Name.zip" for one item, "Archive.zip" for several.
    case compress([URL], format: ArchiveFormat)
    /// Next to the archive: its one top-level item, or all of them in a folder named after it.
    case extract(URL)
}

public struct OperationProgress: Sendable {
    public let completedBytes: Int64
    public let totalBytes: Int64
    public let completedItems: Int
    public let totalItems: Int
    public let currentName: String
    public let eta: TimeInterval?
    /// How far along the operation is cannot be told; `totalBytes` is the size of what it reads.
    public let isIndeterminate: Bool

    public init(
        completedBytes: Int64, totalBytes: Int64, completedItems: Int, totalItems: Int,
        currentName: String, eta: TimeInterval?, isIndeterminate: Bool = false
    ) {
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.currentName = currentName
        self.eta = eta
        self.isIndeterminate = isIndeterminate
    }
}

public struct OperationError: Sendable {
    public let url: URL
    public let message: String

    public init(url: URL, message: String) {
        self.url = url
        self.message = message
    }
}

/// How to reverse one change. `steps` of an `UndoRecord` are in the order the changes were made,
/// so they are reverted from last to first.
public enum UndoStep: Sendable, Equatable {
    case moveBack(from: URL, to: URL)
    case trashCreated(URL)
    case restoreFromTrash(trashURL: URL, original: URL)
    case renameBack(from: URL, to: URL)
    /// A folder that was removed, for want of a Trash, because it had been emptied; reverting
    /// makes it again as it was.
    case recreateFolder(URL, FolderAttributes)
}

/// What a removed folder had, to give to the one made in its place. Owner and ACL are not kept.
public struct FolderAttributes: Sendable, Equatable {
    var mode: Int?
    /// Only the flags an owner may set.
    var flags: UInt32 = 0
    var created: Date?
    var modified: Date?
    var extended: [String: Data] = [:]
}

public struct UndoRecord: Sendable, Equatable {
    public let title: String
    public let steps: [UndoStep]

    public init(title: String, steps: [UndoStep]) {
        self.title = title
        self.steps = steps
    }
}

public struct OperationResult: Sendable {
    /// Items that now exist under a new URL: copies, move destinations, new and renamed items.
    public let created: [URL]
    /// Nil if nothing reversible was done.
    public let undo: UndoRecord?
    /// The items that were skipped over an error.
    public let errors: [OperationError]
    public let cancelled: Bool
    /// The operation that would do again exactly what `undo` reverts: narrowed to the items that
    /// were done if the run fell short, nil if that cannot be told apart.
    let redo: FileOperation?
}

final class CancelFlag: Sendable {
    private let flag = Atomic<Bool>(false)

    var isSet: Bool { flag.load(ordering: .relaxed) }
    func set() { flag.store(true, ordering: .relaxed) }
}

public final class OperationHandle: Sendable {
    /// Keeps only the latest value; finishes with the operation. For one consumer.
    public let progress: AsyncStream<OperationProgress>
    private let flag: CancelFlag
    private let task: Task<OperationResult, Never>

    init(progress: AsyncStream<OperationProgress>, flag: CancelFlag, task: Task<OperationResult, Never>) {
        self.progress = progress
        self.flag = flag
        self.task = task
    }

    public func cancel() { flag.set() }

    public var result: OperationResult {
        get async { await task.value }
    }
}
