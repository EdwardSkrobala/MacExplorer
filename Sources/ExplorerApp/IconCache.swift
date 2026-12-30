import AppKit
import UniformTypeIdentifiers

/// File icons by path. Looking one up reads the file, so it happens off the main thread.
@MainActor final class IconCache {
    private let cache = NSCache<NSString, NSImage>()

    /// Stand-ins while the real icon loads.
    let folderPlaceholder = NSWorkspace.shared.icon(for: .folder)
    let filePlaceholder = NSWorkspace.shared.icon(for: .data)

    func cachedIcon(for path: String) -> NSImage? {
        cache.object(forKey: path as NSString)
    }

    func icon(for path: String) async -> NSImage {
        if let cached = cachedIcon(for: path) { return cached }
        let icon = await Self.load(path)
        cache.setObject(icon, forKey: path as NSString)
        return icon
    }

    @concurrent private static func load(_ path: String) async -> NSImage {
        NSWorkspace.shared.icon(forFile: path)
    }
}
