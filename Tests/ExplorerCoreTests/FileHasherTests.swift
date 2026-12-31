import Foundation
import Testing
import CryptoKit
import Synchronization
@testable import ExplorerCore

@Suite struct FileHasherTests {
    /// Known vectors for the three bytes "abc".
    @Test func knownVectorsForAbc() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = tmp.url.appending(path: "abc.txt")
        try Data("abc".utf8).write(to: file)

        let hashes = try await FileHasher.hash(url: file, algorithms: [.sha256, .md5, .sha1, .sha512])
        #expect(hashes[.sha256] == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(hashes[.md5] == "900150983cd24fb0d6963f7d28e17f72")
        #expect(hashes[.sha1] == "a9993e364706816aba3e25717850c26c9cd0d89d")
        #expect(hashes[.sha512]?.hasPrefix("ddaf35a193617aba") == true)
    }

    @Test func emptyFileSha256() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("empty")

        let hashes = try await FileHasher.hash(url: file, algorithms: [.sha256])
        #expect(hashes[.sha256] == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    /// 3 MiB of bytes 0..255 repeated: streamed result equals hashing the whole Data,
    /// and progress ends at exactly the file size.
    @Test func threeMiBMatchesWholeDataHashAndProgress() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        var data = Data()
        let pattern = Data((0...255).map { UInt8($0) })
        for _ in 0..<(3 * 1_048_576 / 256) { data.append(pattern) }
        #expect(data.count == 3 * 1_048_576)
        let file = tmp.url.appending(path: "big.bin")
        try data.write(to: file)

        let lastProgress = Mutex<Int64>(-1)
        let hashes = try await FileHasher.hash(url: file, algorithms: [.sha256]) { bytes in
            lastProgress.withLock { $0 = bytes }
        }
        let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(hashes[.sha256] == expected)
        #expect(lastProgress.withLock { $0 } == 3 * 1_048_576)
    }

    @Test func onlyRequestedAlgorithmsAreReturned() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("abc")
        try Data("abc".utf8).write(to: file)

        let hashes = try await FileHasher.hash(url: file, algorithms: [.md5])
        #expect(hashes.count == 1)
        #expect(hashes[.md5] == "900150983cd24fb0d6963f7d28e17f72")
    }

    @Test func folderThrows() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")

        await #expect(throws: Error.self) {
            _ = try await FileHasher.hash(url: folder, algorithms: [.sha256])
        }
    }

    /// Each chunk read is autoreleased: without a pool per chunk the whole file stays in memory.
    @Test func memoryDoesNotGrowWithTheFile() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("sparse")
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 384 << 20)
        try handle.close()

        let before = footprint()
        let peak = Mutex<Int64>(0)
        _ = try await FileHasher.hash(url: file, algorithms: [.md5]) { bytes in
            // Every 32 MiB is often enough.
            if bytes % (32 << 20) == 0 { peak.withLock { $0 = max($0, footprint()) } }
        }
        #expect(peak.withLock { $0 } - before < 192 << 20)
    }

    /// A pipe would block the open for ever, so a writer comes by after a while to let it go.
    @Test func fifoIsRefused() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let pipe = tmp.url.appending(path: "pipe")
        let path = pipe.path(percentEncoded: false)
        #expect(mkfifo(path, 0o600) == 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            let writer = open(path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
        }

        await #expect(throws: CocoaError.self) {
            _ = try await FileHasher.hash(url: pipe, algorithms: [.sha256])
        }
    }

    @Test func deviceIsRefused() async {
        await #expect(throws: CocoaError.self) {
            _ = try await FileHasher.hash(url: URL(filePath: "/dev/null"), algorithms: [.sha256])
        }
    }
}

private func footprint() -> Int64 {
    var info = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
        }
    }
    return Int64(info.ri_phys_footprint)
}
