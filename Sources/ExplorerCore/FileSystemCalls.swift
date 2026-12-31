import Foundation

/// Thin wrappers over the POSIX calls the operation engine needs. Paths have no trailing slash,
/// so a symlink is always the link itself.
enum FileSystem {
    struct Failure: Error, LocalizedError {
        let message: String
        /// The item that failed, if not the one the work was started on.
        var path: String?
        var errorDescription: String? { message }

        init(_ message: String, path: String? = nil) {
            self.message = message
            self.path = path
        }
        static func posix(_ code: Int32 = errno) -> Failure { Failure(String(cString: strerror(code))) }
    }

    static let lockFlags = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND)

    /// Part of the system: anything directly in "/" or "/Volumes", and what the system marks as
    /// not to be removed. Asked to trash one of these, macOS may set about copying all of it to the
    /// Trash, and a permanent delete would empty it of whatever the user owns.
    static func isSystemItem(_ path: String, flags: UInt32) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        return path == "/" || parent == "/" || parent == "/Volumes"
            || flags & (UInt32(SF_NOUNLINK) | UInt32(SF_RESTRICTED)) != 0
    }

    /// The folders the system is made of, which are never removed, however they are spelled.
    private static let systemFolders = [
        "/", "/Applications", "/System", "/Library", "/Users", "/usr", "/bin", "/sbin", "/private", "/opt",
        "/Volumes", "/cores", "/etc", "/var", "/tmp",
    ]
    private static let homeFolders = [
        "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Applications",
    ]

    /// What must not be trashed or deleted, known by device and inode rather than by path.
    struct Protection {
        private let system: [stat]
        private let home: [stat]
        private let user: uid_t

        init(home: String, user: uid_t) {
            // Both a link and what it leads to, as of /tmp or a Documents kept elsewhere.
            func identities(_ path: String) -> [stat] {
                var target = stat()
                return [FileSystem.info(path), stat(path, &target) == 0 ? target : nil].compactMap { $0 }
            }
            system = FileSystem.systemFolders.flatMap(identities)
            var folders = [home] + FileSystem.homeFolders.map { FileSystem.join(home, $0) }
            // Whatever holds the home folder takes it along.
            var above = home
            while above.count > 1 {
                above = FileSystem.parent(above)
                folders.append(above)
            }
            self.home = folders.flatMap(identities)
            self.user = user
        }

        /// Why the item at `path` must stay, as the end of a sentence about it; nil if it may go.
        func objection(to path: String, _ info: stat) -> String? {
            if FileSystem.isSystemItem(path, flags: info.st_flags) || system.contains(where: { isSame($0, info) })
                || FileSystem.isVolumeRoot(path, info) {
                return "is part of the system and can\u{2019}t be removed"
            }
            if home.contains(where: { isSame($0, info) }) {
                return "is a home folder or one of its standard folders and can\u{2019}t be removed"
            }
            return info.st_uid == user ? nil : "belongs to another user and can\u{2019}t be removed"
        }
    }

    /// True if the folder at `path` is where a volume is mounted.
    static func isVolumeRoot(_ path: String, _ info: stat) -> Bool {
        guard isDirectory(info) else { return false }
        if let parent = folderInfo(parent(path)), parent.st_dev != info.st_dev { return true }
        var volume = statfs()
        guard statfs(path, &volume) == 0 else { return false }
        let mountPoint = withUnsafeBytes(of: volume.f_mntonname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return self.info(mountPoint).map { isSame($0, info) } ?? false
    }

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

    /// What `path` leads to, following a link; nil if nothing. For the folder an item is in, which
    /// may be reached through one.
    static func folderInfo(_ path: String) -> stat? {
        var info = stat()
        return stat(path, &info) == 0 ? info : nil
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

extension FolderAttributes {
    /// The names the system keeps to itself and may refuse to have set.
    private static let systemNames: Set<String> = ["com.apple.provenance", "com.apple.macl"]

    /// What can be read of the folder at `path`.
    init(reading path: String) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        mode = attributes?[.posixPermissions] as? Int
        created = attributes?[.creationDate] as? Date
        modified = attributes?[.modificationDate] as? Date
        flags = (FileSystem.info(path)?.st_flags ?? 0) & UInt32(UF_SETTABLE)

        let listSize = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard listSize > 0 else { return }
        var list = [CChar](repeating: 0, count: listSize)
        let listed = listxattr(path, &list, listSize, XATTR_NOFOLLOW)
        guard listed > 0 else { return }
        for bytes in list.prefix(listed).split(separator: 0) {
            let name = String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard size >= 0 else { continue }
            var value = Data(count: size)
            let read = value.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
            if read == size { extended[name] = value }
        }
    }

    /// Flags and permissions go last: they can forbid the rest.
    func apply(to path: String) throws {
        for (name, value) in extended {
            let code = value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
            if code != 0, !Self.systemNames.contains(name) { throw FileSystem.Failure.posix() }
        }
        var attributes: [FileAttributeKey: Any] = [:]
        attributes[.creationDate] = created
        attributes[.modificationDate] = modified
        attributes[.posixPermissions] = mode
        try FileManager.default.setAttributes(attributes, ofItemAtPath: path)
        if flags != 0, lchflags(path, flags) != 0 { throw FileSystem.Failure.posix() }
    }
}
