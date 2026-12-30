import Foundation

/// One breadcrumb of the address bar.
public struct PathSegment: Sendable, Equatable {
    public let url: URL
    public let title: String
}

/// The mounted volume a file is on.
public struct VolumeRoot: Sendable, Equatable {
    public let url: URL
    public let name: String
}

public enum PathResolution: Equatable, Sendable {
    case directory(URL), file(URL), invalid
}

public enum PathParser {
    /// Resolves typed address bar text. Packages are files.
    /// `.` and `..` are resolved lexically, so `link/..` is the folder containing the link.
    /// Touches the filesystem: never call on the main thread.
    public static func resolve(_ text: String, relativeTo base: URL) -> PathResolution {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid }

        let expanded = (trimmed as NSString).expandingTildeInPath
        let absolute = expanded.hasPrefix("/") ? expanded : base.path(percentEncoded: false) + "/" + expanded
        let url = URL(filePath: lexicallyNormalized(absolute))
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .invalid
        }
        // Follow a symlink so that a link to a package is a file too.
        let isPackage = (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isPackageKey]))?
            .isPackage ?? false
        return isDirectory.boolValue && !isPackage
            ? .directory(URL(filePath: url.path, directoryHint: .isDirectory))
            : .file(URL(filePath: url.path, directoryHint: .notDirectory))
    }

    /// Removes `.`, `..` and repeated slashes from an absolute path without reading symlinks.
    static func lexicallyNormalized(_ path: String) -> String {
        var components: [Substring] = []
        for component in path.split(separator: "/") {
            switch component {
            case ".": break
            case "..": _ = components.popLast()
            default: components.append(component)
            }
        }
        return "/" + components.joined(separator: "/")
    }

    /// The volume `url` is on; nil if that cannot be told, as when there is nothing at `url`.
    /// Touches the filesystem: never call on the main thread.
    public static func volumeRoot(for url: URL) -> VolumeRoot? {
        guard let values = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeLocalizedNameKey]),
              let volume = values.volume
        else { return nil }
        return VolumeRoot(url: volume, name: values.volumeLocalizedName ?? volume.lastPathComponent)
    }

    /// The volume first, then each folder down to `url`.
    /// Touches the filesystem: never call on the main thread.
    public static func segments(for url: URL) -> [PathSegment] {
        let components = URL(filePath: url.lexicalPath, directoryHint: .isDirectory).pathComponents
        let (root, rootDepth) = enclosingVolume(of: components)

        var current = root.url
        var segments = [PathSegment(url: current, title: root.name)]
        for component in components.dropFirst(rootDepth) {
            current.append(path: component, directoryHint: .isDirectory)
            // Same names as the file table: localized, ":" shown as "/".
            segments.append(PathSegment(url: current, title: FileManager.default.displayName(atPath: current.path)))
        }
        return segments
    }

    /// The volume of the deepest existing ancestor whose root is itself on the path, and how many
    /// of the path's components that root takes. A link into another volume does not count.
    private static func enclosingVolume(of components: [String]) -> (root: VolumeRoot, depth: Int) {
        for length in stride(from: components.count, through: 1, by: -1) {
            let ancestor = URL(
                filePath: NSString.path(withComponents: Array(components.prefix(length))),
                directoryHint: .isDirectory
            )
            guard let root = volumeRoot(for: ancestor) else { continue }
            let rootComponents = root.url.pathComponents
            if components.starts(with: rootComponents) { return (root, rootComponents.count) }
        }
        return (VolumeRoot(url: URL(filePath: "/", directoryHint: .isDirectory), name: "/"), 1)
    }
}
