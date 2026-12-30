import Foundation

/// One breadcrumb of the address bar.
public struct PathSegment: Sendable, Equatable {
    public let url: URL
    public let title: String
}

public enum PathResolution: Equatable {
    case directory(URL), file(URL), invalid
}

public enum PathParser {
    /// Resolves typed address bar text. Packages are files.
    public static func resolve(_ text: String, relativeTo base: URL) -> PathResolution {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid }

        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = (expanded.hasPrefix("/") ? URL(filePath: expanded) : base.appending(path: expanded))
            .standardizedFileURL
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

    /// The volume first, then each folder down to `url`.
    public static func segments(for url: URL) -> [PathSegment] {
        let components = url.standardizedFileURL.pathComponents
        // "/Volumes/<name>/..." belongs to that volume, anything else to the startup volume.
        let volumeDepth = components.count > 2 && components[1] == "Volumes" ? 3 : 1

        var current = URL(
            filePath: NSString.path(withComponents: Array(components.prefix(volumeDepth))),
            directoryHint: .isDirectory
        )
        let volumeName = (try? current.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
        var segments = [PathSegment(url: current, title: volumeName ?? current.lastPathComponent)]

        for component in components.dropFirst(volumeDepth) {
            current.append(path: component, directoryHint: .isDirectory)
            // Same names as the file table: localized, ":" shown as "/".
            segments.append(PathSegment(url: current, title: FileManager.default.displayName(atPath: current.path)))
        }
        return segments
    }
}
