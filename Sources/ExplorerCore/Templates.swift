import Foundation

/// A file or folder offered under New.
public struct Template: Sendable, Equatable {
    /// The file name without its extension.
    public let name: String
    public let url: URL
}

/// The templates folder. All of this reads or writes the disk: keep it off the main thread.
public enum Templates {
    public static let environmentKey = "EXPLORER_TEMPLATES_DIR"

    public static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "MacExplorer/Templates", directoryHint: .isDirectory)
    }

    /// The folder to use: the one `environment` names, else the default.
    public static func directory(environment: [String: String]) -> URL {
        guard let path = environment[environmentKey], !path.isEmpty else { return defaultDirectory }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    private static let starters = [
        ("Text Document.txt", ""),
        ("Markdown Document.md", "# "),
        ("Rich Text Document.rtf", "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0 Helvetica;}}\\f0\\fs24 }"),
    ]

    /// Makes the folder with the starter templates if it is missing. An existing folder is left
    /// as it is, so that a removed or edited template stays that way.
    public static func seed(_ directory: URL) throws {
        guard FileSystem.info(FileSystem.path(directory)) == nil else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, contents) in starters {
            try Data(contents.utf8).write(to: directory.appending(path: name), options: .withoutOverwriting)
        }
    }

    /// The templates, sorted by name. Hidden items are not templates.
    public static func list(in directory: URL) throws -> [Template] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        .map { Template(name: UniqueName.split($0.lastPathComponent).0, url: $0) }
        .sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame
                ? $0.url.lastPathComponent < $1.url.lastPathComponent : order == .orderedAscending
        }
    }
}
