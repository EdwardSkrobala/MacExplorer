import Foundation
import Darwin

/// What a user can do with an item, Finder-style.
public enum Access: String, Sendable {
    case readWrite = "Read & Write"
    case readOnly = "Read only"
    case writeOnly = "Write only"
    case none = "No Access"
}

/// Permissions of one item, read with lstat. Read side only — changes go
/// through the file-operation engine (and PrivilegedRunner for other users').
/// Touches the filesystem: call from a background task, never the main thread.
public struct PermissionInfo: Sendable, Equatable {
    public let owner: String
    public let group: String
    /// st_mode & 0o7777 — the nine permission bits plus setuid/setgid/sticky.
    public let mode: UInt16
    public let hasACL: Bool

    public init(owner: String, group: String, mode: UInt16, hasACL: Bool) {
        self.owner = owner
        self.group = group
        self.mode = mode
        self.hasACL = hasACL
    }

    public var ownerAccess: Access { Self.access(read: mode & 0o400 != 0, write: mode & 0o200 != 0) }
    public var groupAccess: Access { Self.access(read: mode & 0o040 != 0, write: mode & 0o020 != 0) }
    public var everyoneAccess: Access { Self.access(read: mode & 0o004 != 0, write: mode & 0o002 != 0) }

    /// Nine characters like `ls -l`: rwx per triple, s/t for the special bits.
    public var unixString: String {
        var chars: [Character] = []
        chars.append(mode & 0o400 != 0 ? "r" : "-")
        chars.append(mode & 0o200 != 0 ? "w" : "-")
        chars.append(executeChar(execute: 0o100, special: 0o4000, upper: "S", lower: "s"))
        chars.append(mode & 0o040 != 0 ? "r" : "-")
        chars.append(mode & 0o020 != 0 ? "w" : "-")
        chars.append(executeChar(execute: 0o010, special: 0o2000, upper: "S", lower: "s"))
        chars.append(mode & 0o004 != 0 ? "r" : "-")
        chars.append(mode & 0o002 != 0 ? "w" : "-")
        chars.append(executeChar(execute: 0o001, special: 0o1000, upper: "T", lower: "t"))
        return String(chars)
    }

    /// Octal like `ls -l`, e.g. "755" or "4755".
    public var octal: String { String(mode, radix: 8) }

    /// Reads the item itself — lstat, never follows symlinks.
    public static func read(_ url: URL) throws -> PermissionInfo {
        let path = url.path(percentEncoded: false)
        var info = stat()
        guard lstat(path, &info) == 0 else { throw posixError("lstat") }
        return PermissionInfo(
            owner: userName(uid: info.st_uid) ?? String(info.st_uid),
            group: groupName(gid: info.st_gid) ?? String(info.st_gid),
            mode: UInt16(info.st_mode & 0o7777),
            hasACL: hasExtendedACL(path)
        )
    }

    // MARK: - Helpers

    /// The third character of a triple: x, or s/t when a special bit is set.
    private func executeChar(execute: UInt16, special: UInt16, upper: Character, lower: Character) -> Character {
        if mode & special != 0 {
            return mode & execute != 0 ? lower : upper
        }
        return mode & execute != 0 ? "x" : "-"
    }

    private static func access(read: Bool, write: Bool) -> Access {
        switch (read, write) {
        case (true, true): return .readWrite
        case (true, false): return .readOnly
        case (false, true): return .writeOnly
        case (false, false): return .none
        }
    }

    // The `_r` calls: the plain ones share one static buffer between all threads.
    private static func userName(uid: uid_t) -> String? {
        var entry = passwd()
        var found: UnsafeMutablePointer<passwd>?
        return withEntryBuffer { buffer in
            let code = getpwuid_r(uid, &entry, buffer.baseAddress, buffer.count, &found)
            return (code, code == 0 && found != nil ? String(cString: entry.pw_name) : nil)
        }
    }

    private static func groupName(gid: gid_t) -> String? {
        var entry = Darwin.group()
        var found: UnsafeMutablePointer<Darwin.group>?
        return withEntryBuffer { buffer in
            let code = getgrgid_r(gid, &entry, buffer.baseAddress, buffer.count, &found)
            return (code, code == 0 && found != nil ? String(cString: entry.gr_name) : nil)
        }
    }

    /// Runs `body` with a bigger buffer for as long as it answers ERANGE: groups with many
    /// members need a lot of room.
    private static func withEntryBuffer(
        _ body: (UnsafeMutableBufferPointer<CChar>) -> (code: Int32, name: String?)
    ) -> String? {
        var size = 4096
        while true {
            var buffer = [CChar](repeating: 0, count: size)
            let result = buffer.withUnsafeMutableBufferPointer { body($0) }
            guard result.code == ERANGE, size < 1 << 22 else { return result.name }
            size *= 4
        }
    }

    private static func hasExtendedACL(_ path: String) -> Bool {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return false }
        acl_free(UnsafeMutableRawPointer(acl))
        return true
    }

    private static func posixError(_ function: String) -> Error {
        NSError(
            domain: NSPOSIXErrorDomain, code: Int(errno),
            userInfo: [NSLocalizedDescriptionKey: "\(function): \(String(cString: strerror(errno)))"])
    }
}