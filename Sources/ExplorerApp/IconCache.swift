import AppKit
import ExplorerCore
import UniformTypeIdentifiers

/// File icons. Looking one up reads the file, so it happens off the main thread.
@MainActor final class IconCache {
    /// What an icon is shared by: the type for a regular file, else the item itself.
    enum Key: Hashable, Sendable {
        case type(UTType)
        case path(String)

        init(_ item: FileItem) {
            if !item.isDirectory, !item.isPackage, !item.isSymlink {
                self = .type(UTType(filenameExtension: item.url.pathExtension) ?? .data)
            } else {
                self = .path(item.url.path(percentEncoded: false))
            }
        }

        fileprivate var cacheKey: NSString {
            switch self {
            case .type(let type): "type:\(type.identifier)" as NSString
            case .path(let path): path as NSString
            }
        }
    }

    private let cache = NSCache<NSString, NSImage>()
    private var loading: [Key: Task<NSImage, Never>] = [:]

    /// Stand-ins while the real icon loads.
    let folderPlaceholder = NSWorkspace.shared.icon(for: .folder)
    let filePlaceholder = NSWorkspace.shared.icon(for: .data)

    init() {
        cache.countLimit = 2000
    }

    func cachedIcon(for key: Key) -> NSImage? {
        cache.object(forKey: key.cacheKey)
    }

    /// Callers asking for the same key while it loads share the one load.
    func icon(for key: Key) async -> NSImage {
        if let cached = cachedIcon(for: key) { return cached }
        if let task = loading[key] { return await task.value }
        let task = Task { await Self.load(key) }
        loading[key] = task
        let icon = await task.value
        cache.setObject(icon, forKey: key.cacheKey)
        loading[key] = nil
        return icon
    }

    @concurrent private static func load(_ key: Key) async -> NSImage {
        switch key {
        case .type(let type): NSWorkspace.shared.icon(for: type)
        case .path(let path): NSWorkspace.shared.icon(forFile: path)
        }
    }
}
