import Foundation

/// Folder sizes as summed, each kept until the folder's modification date changes. The date does
/// not change for what happens deeper down, so Refresh has to `removeAll`.
public actor SizeCache {
    private var sizes = LRU<String, (stamp: Date, size: Int64)>(limit: 5000)
    private var generation = 0

    public init() {}

    /// The known size, if the folder has not changed since.
    public func cachedSize(of folder: URL) -> Int64? {
        guard let entry = sizes.value(for: folder.lexicalPath), entry.stamp == modificationStamp(folder)
        else { return nil }
        return entry.size
    }

    /// As `SizeCalculator.totalSize`. Cancelling the task throws CancellationError and keeps nothing.
    public func size(of folder: URL) async throws -> Int64 {
        if let size = cachedSize(of: folder) { return size }
        let before = generation
        // Read first, so that a change during the sum is seen next time.
        let stamp = modificationStamp(folder)
        let size = try await SizeCalculator.totalSize(of: [folder])
        if let stamp, before == generation { sizes.set((stamp, size), for: folder.lexicalPath) }
        return size
    }

    public func removeAll() {
        generation += 1
        sizes.removeAll()
    }
}
