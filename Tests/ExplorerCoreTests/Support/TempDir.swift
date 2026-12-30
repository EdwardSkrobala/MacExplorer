import Foundation

/// A unique temporary directory, removed by `remove()`.
/// Tests call it with `defer`, so cleanup never depends on `deinit` timing.
final class TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "ExplorerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func file(_ name: String, bytes: Int = 0) throws -> URL {
        let file = url.appending(path: name, directoryHint: .notDirectory)
        try Data(count: bytes).write(to: file)
        return file
    }

    @discardableResult
    func dir(_ name: String) throws -> URL {
        let dir = url.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
    }

    @discardableResult
    func symlink(_ name: String, to target: String) throws -> URL {
        let link = url.appending(path: name, directoryHint: .notDirectory)
        try FileManager.default.createSymbolicLink(atPath: link.path(percentEncoded: false), withDestinationPath: target)
        return link
    }
}
