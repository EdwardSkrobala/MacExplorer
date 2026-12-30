import Foundation

/// Thin wrappers over the POSIX calls the operation engine needs. Paths have no trailing slash,
/// so a symlink is always the link itself.
enum FileSystem {
    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }

        init(_ message: String) { self.message = message }
        static func posix(_ code: Int32 = errno) -> Failure { Failure(String(cString: strerror(code))) }
    }

    static let lockFlags = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND)

    static func path(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    static func url(_ path: String, isDirectory: Bool) -> URL {
        URL(filePath: path, directoryHint: isDirectory ? .isDirectory : .notDirectory)
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }

    static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// Nil if there is nothing at `path`.
    static func info(_ path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }

    static func existingInfo(_ path: String) throws -> stat {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw Failure.posix() }
        return info
    }

    static func isDirectory(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFDIR }

    static func isSame(_ a: stat, _ b: stat) -> Bool { a.st_dev == b.st_dev && a.st_ino == b.st_ino }

    static func isPackage(_ path: String) -> Bool {
        (try? url(path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }

    /// True if `ancestor` is `path` or one of the folders containing it, however they are spelled.
    static func contains(_ ancestor: stat, path: String) -> Bool {
        guard let resolved = realpath(path, nil) else { return false }
        defer { free(resolved) }
        var current = String(cString: resolved)
        while true {
            if let info = info(current), isSame(info, ancestor) { return true }
            if current == "/" || current.isEmpty { return false }
            current = parent(current)
        }
    }

    static func children(_ path: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: path).sorted()
    }

    static func isCaseSensitive(_ folder: String) -> Bool {
        let values = try? url(folder, isDirectory: true).resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        return values?.volumeSupportsCaseSensitiveNames ?? false
    }

    static func makeDirectory(_ path: String) throws {
        guard mkdir(path, 0o777) == 0 else { throw Failure.posix() }
    }

    static func removeEmptyDirectory(_ path: String) throws {
        guard rmdir(path) == 0 else { throw Failure.posix() }
    }

    static func unlinkItem(_ path: String) throws {
        guard unlink(path) == 0 else { throw Failure.posix() }
    }

    /// Renames without ever overwriting.
    static func renameExclusively(_ source: String, to target: String) -> Int32 {
        if renamex_np(source, target, UInt32(RENAME_EXCL)) == 0 { return 0 }
        guard errno == ENOTSUP else { return errno }
        // A file system without the exclusive flag.
        if info(target) != nil { return EEXIST }
        return rename(source, target) == 0 ? 0 : errno
    }

    static func copyAttributes(from source: String, to target: String) throws {
        guard copyfile(source, target, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_NOFOLLOW)) == 0 else {
            throw Failure.posix()
        }
    }

    /// Removes a tree the engine itself made (a partial or unwanted copy), locks and all.
    /// Never used on the user's items.
    static func discard(_ path: String) {
        guard let info = info(path) else { return }
        if info.st_flags & lockFlags != 0 { lchflags(path, info.st_flags & ~lockFlags) }
        if isDirectory(info) {
            lchmod(path, info.st_mode & 0o7777 | 0o700)
            for child in (try? children(path)) ?? [] { discard(join(path, child)) }
            rmdir(path)
        } else {
            unlink(path)
        }
    }
}
