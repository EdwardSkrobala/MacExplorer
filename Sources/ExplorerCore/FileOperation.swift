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
    /// Replaces the Finder tags of each item.
    case setTags([TagChange])
    /// Sets one extended attribute on one item, recording the old value for undo.
    case setXattr(URL, name: String, value: Data)
    /// Removes one extended attribute from one item, recording the old value for undo.
    case removeXattr(URL, name: String)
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
    case restoreTags(URL, TagSnapshot)
    /// Puts an extended attribute back; a nil `previous` means it was absent, so undo removes it.
    case restoreXattr(URL, name: String, previous: Data?)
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

/// Which item was at a path, whatever it is called.
struct FileIdentity: Sendable, Equatable {
    let device: dev_t
    let inode: ino_t
    let isRegularFile: Bool

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        isRegularFile = info.st_mode & S_IFMT == S_IFREG
    }

    static func == (a: Self, b: Self) -> Bool { a.device == b.device && a.inode == b.inode }

    /// A program that saves a file by writing a new one in its place leaves another inode under the
    /// same name. For a step that only gives the item its old name or place back, that is the item.
    func stillStands(for step: UndoStep, found: FileIdentity) -> Bool {
        if self == found { return true }
        switch step {
        case .renameBack, .moveBack, .restoreTags: return isRegularFile && found.isRegularFile && device == found.device
        case .trashCreated, .restoreFromTrash, .recreateFolder, .restoreXattr: return false
        }
    }

    /// Nil if there is nothing at `path`.
    init?(at path: String) {
        guard let info = FileSystem.info(path) else { return nil }
        self.init(info)
    }
}

extension UndoStep {
    /// Where the item that reverting acts on is now; nil if reverting makes a new one.
    var actsOn: URL? {
        switch self {
        case let .moveBack(from, _), let .renameBack(from, _): from
        case let .trashCreated(url), let .restoreTags(url, _), let .restoreXattr(url, _, _): url
        case let .restoreFromTrash(trashURL, _): trashURL
        case .recreateFolder: nil
        }
    }
}

/// A step and the item it was recorded for.
struct RecordedStep: Sendable, Equatable {
    let step: UndoStep
    let identity: FileIdentity?

    /// Records which item is there now.
    init(_ step: UndoStep) {
        self.step = step
        identity = step.actsOn.flatMap { FileIdentity(at: FileSystem.path($0)) }
    }
}

public struct UndoRecord: Sendable, Equatable {
    public let title: String
    public let steps: [UndoStep]
    /// One for each step. Reverting refuses to act if another item is there by now; nil is not checked.
    private(set) var identities: [FileIdentity?]

    public init(title: String, steps: [UndoStep]) {
        self.title = title
        self.steps = steps
        identities = steps.map { _ in nil }
    }

    init(title: String, recorded: [RecordedStep]) {
        self.title = title
        steps = recorded.map(\.step)
        identities = recorded.map(\.identity)
    }

    /// Without the identities of what is at or below `paths`, where new copies have been made.
    func forgettingIdentities(under paths: [String]) -> UndoRecord {
        var record = self
        for (index, step) in steps.enumerated() {
            guard let url = step.actsOn else { continue }
            let path = FileSystem.path(url)
            if paths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { record.identities[index] = nil }
        }
        return record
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
    /// Where a revert had to make new items, having no way to move the old ones back.
    var rebuilt: [String] = []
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
