import Foundation

public enum DropOperation: Sendable, Equatable {
    case copy, move
}

/// What dropping files on a folder does. Pure: paths are compared as spelled, and nothing is read
/// from disk. The engine checks again by identity before anything moves.
public enum DropPolicy {
    /// The folder a drop goes into: the hovered row if it is a folder, else the current one.
    public static func destination(hovered: URL?, isFolder: Bool, current: URL) -> URL {
        if let hovered, isFolder { hovered } else { current }
    }

    /// True if `folder` is one of `sources`, or inside one.
    public static func isInside(_ folder: URL, _ sources: [URL]) -> Bool {
        let path = folder.lexicalPath
        return sources.contains {
            let source = $0.lexicalPath
            return path == source || path.hasPrefix(source == "/" ? source : source + "/")
        }
    }

    /// Nil if nothing is to happen. ⌥ copies and ⌘ moves; else it is a move within a volume and a
    /// copy between volumes. `mounts` are the mount points.
    public static func operation(
        sources: [URL], into folder: URL, mounts: [String], option: Bool, command: Bool
    ) -> DropOperation? {
        guard !sources.isEmpty, !isInside(folder, sources) else { return nil }
        let target = volume(of: folder.lexicalPath, mounts: mounts)
        let operation: DropOperation = if option {
            .copy
        } else if command || sources.allSatisfy({ volume(of: $0.lexicalPath, mounts: mounts) == target }) {
            .move
        } else {
            .copy
        }
        // Moving what is there already is nothing.
        let home = folder.lexicalPath
        if operation == .move, sources.allSatisfy({ $0.deletingLastPathComponent().lexicalPath == home }) {
            return nil
        }
        return operation
    }

    /// The mount point `path` is under.
    static func volume(of path: String, mounts: [String]) -> String {
        mounts.filter { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
            .max { $0.count < $1.count } ?? "/"
    }
}
