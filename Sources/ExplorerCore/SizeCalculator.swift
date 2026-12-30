import Foundation

public enum SizeCalculator {
    private static let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
    private static let entriesPerCancellationCheck = 256

    /// Sum of logical file sizes (fileSizeKey) of the items; folders recursed (symlinks not followed,
    /// packages recursed). What cannot be read is left out. A symlink counts as the link itself.
    /// Cooperative cancellation: throws CancellationError promptly (checks every 256 entries).
    @concurrent public static func totalSize(of urls: [URL]) async throws -> Int64 {
        var total: Int64 = 0
        var count = 0
        for url in urls {
            if count % entriesPerCancellationCheck == 0 { try Task.checkCancellation() }
            count += 1
            // The URL of a listing carries the values read then.
            var url = url
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            guard values.isDirectory == true else {
                total += Int64(values.fileSize ?? 0)
                continue
            }
            guard let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: Array(keys), options: [],
                errorHandler: { _, _ in true }
            ) else { continue }
            var more = true
            while more {
                if count % entriesPerCancellationCheck == 0 { try Task.checkCancellation() }
                // A large tree would otherwise pile up autoreleased URLs.
                autoreleasepool {
                    guard let entry = enumerator.nextObject() as? URL else {
                        more = false
                        return
                    }
                    count += 1
                    let values = try? entry.resourceValues(forKeys: keys)
                    if values?.isDirectory != true { total += Int64(values?.fileSize ?? 0) }
                }
            }
        }
        // A sum that was not wanted any more is not returned, however small.
        try Task.checkCancellation()
        return total
    }
}
