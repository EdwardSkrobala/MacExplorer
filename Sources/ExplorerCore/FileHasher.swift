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
    /// Refuses folders.
    public static func hash(
        url: URL,
        algorithms: Set<HashAlgorithm>,
        progress: @Sendable (Int64) -> Void = { _ in }
    ) async throws -> [HashAlgorithm: String] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory) else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard !isDirectory.boolValue else {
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
                let chunk = try handle.read(upToCount: chunkSize) ?? Data()
                if chunk.isEmpty { break }
                sha256?.update(data: chunk)
                sha512?.update(data: chunk)
                md5?.update(data: chunk)
                sha1?.update(data: chunk)
                total += Int64(chunk.count)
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