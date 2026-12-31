import Foundation
import CryptoKit

/// Hash algorithms the Get Info panel offers. The raw value is what the UI shows.
public enum HashAlgorithm: String, CaseIterable, Sendable {
    case sha256, md5, sha1, sha512
}

/// Streams a file in 1 MiB chunks and digests it with CryptoKit.
/// Touches the filesystem: call from a background task, never the main thread.
public enum FileHasher {
    private static let chunkSize = 1 << 20

    /// Lowercase hex digests for the requested algorithms.
    /// Reads in 1 MiB chunks, checks cancellation between chunks and throws
    /// `CancellationError`. `progress` receives the bytes read so far.
    /// Refuses folders, and whatever else is not a regular file (a pipe would block the open for
    /// ever, a device would never end). Follows symlinks: a link is hashed as its target.
    public static func hash(
        url: URL,
        algorithms: Set<HashAlgorithm>,
        progress: @Sendable (Int64) -> Void = { _ in }
    ) async throws -> [HashAlgorithm: String] {
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }

        var sha256: SHA256? = algorithms.contains(.sha256) ? SHA256() : nil
        var sha512: SHA512? = algorithms.contains(.sha512) ? SHA512() : nil
        var md5: Insecure.MD5? = algorithms.contains(.md5) ? Insecure.MD5() : nil
        var sha1: Insecure.SHA1? = algorithms.contains(.sha1) ? Insecure.SHA1() : nil

        let handle = try FileHandle(forReadingFrom: url)
        var total: Int64 = 0
        do {
            while true {
                try Task.checkCancellation()
                // The bytes read are autoreleased, and nothing here suspends: without a pool
                // per chunk the whole file would be held until the hash ends.
                let count = try autoreleasepool {
                    let chunk = try handle.read(upToCount: chunkSize) ?? Data()
                    sha256?.update(data: chunk)
                    sha512?.update(data: chunk)
                    md5?.update(data: chunk)
                    sha1?.update(data: chunk)
                    return chunk.count
                }
                if count == 0 { break }
                total += Int64(count)
                progress(total)
            }
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }

        var result: [HashAlgorithm: String] = [:]
        if let hasher = sha256 { result[.sha256] = hasher.finalize().hexString }
        if let hasher = sha512 { result[.sha512] = hasher.finalize().hexString }
        if let hasher = md5 { result[.md5] = hasher.finalize().hexString }
        if let hasher = sha1 { result[.sha1] = hasher.finalize().hexString }
        return result
    }
}

private extension Sequence where Element == UInt8 {
    /// Lowercase hex, e.g. CryptoKit digests.
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}