import Foundation
import Synchronization
@testable import ExplorerCore

/// Records what an operation asked, and answers with fixed choices.
final class Answers: Sendable {
    private struct State {
        var conflicts: [ConflictRequest] = []
        var errors: [OperationError] = []
    }

    private let state = Mutex(State())
    private let conflict: ConflictChoice
    private let applyToAll: Bool
    private let error: @Sendable (OperationError, Int) -> ErrorChoice
    private let skipAll: Bool

    init(
        conflict: ConflictChoice = .skip, applyToAll: Bool = false, errorsToAll: Bool = false,
        error: @escaping @Sendable (OperationError, Int) -> ErrorChoice = { _, _ in .skip }
    ) {
        self.conflict = conflict
        self.applyToAll = applyToAll
        self.error = error
        skipAll = errorsToAll
    }

    var conflicts: [ConflictRequest] { state.withLock { $0.conflicts } }
    var errors: [OperationError] { state.withLock { $0.errors } }

    func run(_ operation: FileOperation, on queue: FileOperationQueue = FileOperationQueue()) async -> OperationResult {
        await start(operation, on: queue).result
    }

    func start(_ operation: FileOperation, on queue: FileOperationQueue) async -> OperationHandle {
        await queue.run(operation, conflicts: { request in
            self.state.withLock { $0.conflicts.append(request) }
            return (self.conflict, self.applyToAll)
        }, errors: { error in
            let count = self.state.withLock {
                $0.errors.append(error)
                return $0.errors.count
            }
            return (self.error(error, count), self.skipAll)
        })
    }
}

extension OperationResult {
    /// Deletes exactly what this operation put in the Trash.
    func removeTrashed() {
        for case let .restoreFromTrash(trashURL, _) in undo?.steps ?? [] {
            try? FileManager.default.removeItem(at: trashURL)
        }
    }
}

extension URL {
    var plainPath: String { FileSystem.path(self) }
    var exists: Bool { FileSystem.info(plainPath) != nil }
    var text: String? { try? String(contentsOf: self, encoding: .utf8) }
}

/// Every entry under a folder, as sorted relative paths.
func tree(_ folder: URL) -> [String] {
    let path = folder.plainPath
    return ((try? FileManager.default.subpathsOfDirectory(atPath: path)) ?? []).sorted()
}

func write(_ text: String, to url: URL) throws {
    try Data(text.utf8).write(to: url)
}
