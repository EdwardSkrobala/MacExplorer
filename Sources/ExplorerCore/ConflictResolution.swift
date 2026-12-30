import Foundation

public enum ConflictChoice: Sendable {
    /// The existing item goes to the Trash.
    case replace
    case skip
    case keepBoth
}

public struct ConflictRequest: Sendable {
    public let source: URL
    public let existing: URL
    /// How many items were done before this one.
    public let index: Int
    /// How many items follow this one.
    public let remaining: Int

    public init(source: URL, existing: URL, index: Int, remaining: Int) {
        self.source = source
        self.existing = existing
        self.index = index
        self.remaining = remaining
    }
}

/// Asked when a file would land on an existing one. To cancel the operation instead, call
/// `OperationHandle.cancel()` before returning.
public typealias ConflictResolver = @Sendable (ConflictRequest) async -> (ConflictChoice, applyToAll: Bool)

public enum ErrorChoice: Sendable {
    case skip
    case retry
    case cancel
}

/// Asked when an item fails. `applyToAll` is honoured for `.skip` only: every later failure is then
/// skipped without asking.
public typealias ErrorResolver = @Sendable (OperationError) async -> (ErrorChoice, applyToAll: Bool)
