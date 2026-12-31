import Foundation
import Darwin

/// Reads and decodes extended attributes. Read side only — writes go through
/// the file-operation engine (`FileOperationEngine`), never from here.
/// Touches the filesystem: call from a background task, never the main thread.
public enum ExtendedAttributes {
    /// Sorted attribute names of the file itself. Never follows symlinks.
    public static func names(of url: URL) throws -> [String] {
        let path = url.path(percentEncoded: false)
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { throw posixError("listxattr") }
        guard size > 0 else { return [] }
        var buffer = Data(count: size)
        let written = buffer.withUnsafeMutableBytes { raw in
            listxattr(path, raw.bindMemory(to: Int8.self).baseAddress, size, XATTR_NOFOLLOW)
        }
        guard written >= 0 else { throw posixError("listxattr") }
        // Names are NUL-separated; the list can shrink between the two calls.
        let count = Swift.min(written, size)
        let text = String(decoding: buffer.prefix(count), as: UTF8.self)
        return text.components(separatedBy: "\0").filter { !$0.isEmpty }.sorted()
    }

    /// The attribute's bytes, or nil when it is absent. Never follows symlinks.
    public static func value(_ name: String, of url: URL) throws -> Data? {
        let path = url.path(percentEncoded: false)
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else {
            if errno == ENOATTR { return nil }
            throw posixError("getxattr")
        }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { raw in
            getxattr(path, name, raw.baseAddress, size, 0, XATTR_NOFOLLOW)
        }
        guard read >= 0 else {
            if errno == ENOATTR { return nil }
            throw posixError("getxattr")
        }
        return data.subdata(in: 0..<Swift.min(read, size))
    }

    /// Sets an attribute. Only the file-operation engine may call this.
    internal static func write(_ name: String, _ value: Data, at path: String) throws {
        let code = value.withUnsafeBytes { raw in
            setxattr(path, name, raw.baseAddress, value.count, 0, XATTR_NOFOLLOW)
        }
        guard code == 0 else { throw posixError("setxattr") }
    }

    /// Removes an attribute; removing what is not there is done. Only the engine may call this.
    internal static func remove(_ name: String, at path: String) throws {
        let code = removexattr(path, name, XATTR_NOFOLLOW)
        guard code == 0 || errno == ENOATTR else { throw posixError("removexattr") }
    }

    /// Readable text for the well-known attributes, else UTF-8 text when the
    /// bytes decode, else hex like "0a 1b …".
    public static func display(_ name: String, _ data: Data) -> String {
        switch name {
        case "com.apple.quarantine":
            return String(decoding: data, as: UTF8.self)
        case "com.apple.metadata:kMDItemWhereFroms":
            if let urls = stringArray(data) { return urls.joined(separator: "\n") }
        case "com.apple.metadata:_kMDItemUserTags":
            if let tags = stringArray(data) {
                return tags.map(stripColourSuffix).joined(separator: "\n")
            }
        case "com.apple.FinderInfo":
            return hex(data)
        default:
            break
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        return hex(data)
    }

    // MARK: - Helpers

    /// A plist array of strings, when the data decodes as one.
    private static func stringArray(_ data: Data) -> [String]? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
            return nil
        }
        return plist as? [String]
    }

    /// "Work\n0" → "Work": the trailing newline+digit is the colour.
    private static func stripColourSuffix(_ tag: String) -> String {
        guard let newline = tag.lastIndex(of: "\n") else { return tag }
        let suffix = tag[tag.index(after: newline)...]
        guard suffix.count == 1, suffix.first?.wholeNumberValue != nil else { return tag }
        return String(tag[..<newline])
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    private static func posixError(_ function: String) -> Error {
        NSError(
            domain: NSPOSIXErrorDomain, code: Int(errno),
            userInfo: [NSLocalizedDescriptionKey: "\(function): \(String(cString: strerror(errno)))"])
    }
}