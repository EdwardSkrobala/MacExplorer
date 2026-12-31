import Foundation

/// The colour of a tag, as Finder numbers them.
public enum TagColor: Int, Sendable, Codable, CaseIterable {
    case none, gray, green, purple, blue, yellow, red, orange
}

public struct FileTag: Hashable, Sendable, Codable {
    public var name: String
    public var color: TagColor

    public init(name: String, color: TagColor) {
        self.name = name
        self.color = color
    }

    /// Finder's seven, in the order of its menu.
    public static let standard: [FileTag] = [
        FileTag(name: "Red", color: .red), FileTag(name: "Orange", color: .orange),
        FileTag(name: "Yellow", color: .yellow), FileTag(name: "Green", color: .green),
        FileTag(name: "Blue", color: .blue), FileTag(name: "Purple", color: .purple),
        FileTag(name: "Gray", color: .gray),
    ]
}

/// The tags one item is to have, in place of those it has.
public struct TagChange: Sendable, Equatable {
    public let url: URL
    public let tags: [FileTag]

    public init(url: URL, tags: [FileTag]) {
        self.url = url
        self.tags = tags
    }
}

/// An item's tag attributes as they are on disk; nil where there is none.
public struct TagSnapshot: Sendable, Equatable {
    var userTags: Data?
    var finderInfo: Data?
}

/// Finder's tags. Reads touch the filesystem; write with `FileOperation.setTags`, which can be undone.
public enum TagStore {
    private static let userTags = "com.apple.metadata:_kMDItemUserTags"
    private static let finderInfo = "com.apple.FinderInfo"

    /// A link's own tags. Empty too for what cannot be read.
    public static func tags(of url: URL) -> [FileTag] {
        guard let data = attribute(userTags, at: url.lexicalPath) else {
            // An item labelled the old way has only a colour.
            var url = url
            url.removeAllCachedResourceValues()
            let label = (try? url.resourceValues(forKeys: [.labelNumberKey]))?.labelNumber ?? 0
            return FileTag.standard.filter { $0.color.rawValue == label }
        }
        let entries = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String] ?? []
        return entries.compactMap { entry in
            let parts = entry.split(separator: "\n", omittingEmptySubsequences: false)
            guard let name = parts.first, !name.isEmpty else { return nil }
            let color = parts.count > 1 ? Int(parts[1]).flatMap(TagColor.init) : nil
            return FileTag(name: String(name), color: color ?? .none)
        }
    }

    /// The tags of those that have any.
    @concurrent public static func tags(of urls: [URL]) async -> [URL: [FileTag]] {
        var found: [URL: [FileTag]] = [:]
        for url in urls {
            if Task.isCancelled { break }
            let tags = tags(of: url)
            if !tags.isEmpty { found[url] = tags }
        }
        return found
    }

    /// As Finder's menu: takes `tag` off if every item has it, else gives it to those without.
    @concurrent public static func changes(toggling tag: FileTag, on urls: [URL]) async -> [TagChange] {
        let current = urls.map { ($0, tags(of: $0)) }
        let remove = current.allSatisfy { $0.1.contains { $0.name == tag.name } }
        return current.compactMap { url, tags in
            let has = tags.contains { $0.name == tag.name }
            if remove { return TagChange(url: url, tags: tags.filter { $0.name != tag.name }) }
            return has ? nil : TagChange(url: url, tags: tags + [tag])
        }
    }

    static func snapshot(_ path: String) -> TagSnapshot {
        TagSnapshot(userTags: attribute(userTags, at: path), finderInfo: attribute(finderInfo, at: path))
    }

    static func write(_ tags: [FileTag], to path: String) throws {
        let url = URL(filePath: path)
        // The system's setter keeps the Finder label in step, but knows only names.
        try (url as NSURL).setResourceValue(tags.map(\.name), forKey: .tagNamesKey)
        let entries = tags.map { "\($0.name)\n\($0.color.rawValue)" }
        try set(userTags, PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0), at: path)
    }

    static func restore(_ snapshot: TagSnapshot, to path: String) throws {
        try set(userTags, snapshot.userTags, at: path)
        try set(finderInfo, snapshot.finderInfo, at: path)
    }

    private static func attribute(_ name: String, at path: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { return nil }
        var value = Data(count: size)
        let read = value.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return read == size ? value : nil
    }

    private static func set(_ name: String, _ value: Data?, at path: String) throws {
        let code = if let value {
            value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
        } else {
            removexattr(path, name, XATTR_NOFOLLOW)
        }
        if code != 0, !(value == nil && errno == ENOATTR) { throw FileSystem.Failure.posix() }
    }
}
