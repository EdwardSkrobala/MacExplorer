import Foundation

/// The palette of tab colours. The order is part of the hash and of the stored form: append nothing.
public enum TabColor: Int, Codable, Sendable, CaseIterable {
    case red, orange, yellow, green, teal, blue, purple, pink
}

/// What the user chose for a tab. A manual choice, "None" (`off`) included, always wins.
public enum TabColorChoice: Codable, Equatable, Sendable {
    case automatic
    case off
    case manual(TabColor)

    /// The colour to draw, given the one the location gives.
    public func resolved(automatic color: TabColor) -> TabColor? {
        switch self {
        case .automatic: color
        case .off: nil
        case .manual(let chosen): chosen
        }
    }
}

/// "Path starts with `prefix` → `color`", by whole path components. Set in Settings from M6.
public struct TabColorRule: Codable, Equatable, Sendable {
    /// An absolute path; matches it and what is inside it. Compared as text.
    public var prefix: String
    public var color: TabColor

    public init(prefix: String, color: TabColor) {
        self.prefix = prefix
        self.color = color
    }
}

/// Automatic tab colour by location.
public struct TabColorRules: Codable, Equatable, Sendable {
    /// The first that matches wins.
    public var rules: [TabColorRule]

    public init(rules: [TabColorRule] = []) {
        self.rules = rules
    }

    /// The colour of the project folder if there is one (from `projectRoot(of:home:badges:)`),
    /// else of a matching rule, else of the top-level folder. By text alone.
    public func color(for folder: URL, projectRoot: URL?, home: URL) -> TabColor {
        if let projectRoot { return Self.paletteColor(for: projectRoot) }
        let path = folder.lexicalPath
        if let rule = rules.first(where: { Self.path(path, isWithin: $0.prefix) }) { return rule.color }
        return Self.paletteColor(for: Self.topLevelFolder(of: folder, home: home))
    }

    private static func path(_ path: String, isWithin prefix: String) -> Bool {
        guard prefix.hasPrefix("/") else { return false }
        let root = PathParser.lexicallyNormalized(prefix)
        return root == "/" || path == root || path.hasPrefix(root + "/")
    }

    /// The same for the same path on every launch (FNV-1a), unlike `hashValue`.
    public static func paletteColor(for root: URL) -> TabColor {
        let bytes = root.lexicalPath.precomposedStringWithCanonicalMapping.utf8
        let hash = bytes.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return TabColor.allCases[Int(hash % UInt64(TabColor.allCases.count))]
    }

    /// The folder's ancestor (or itself) directly under Home, else directly under its volume;
    /// Home or the volume itself for those.
    public static func topLevelFolder(of folder: URL, home: URL) -> URL {
        let parts = folder.lexicalPath.split(separator: "/")
        let base = baseDepth(of: parts, home: home.lexicalPath.split(separator: "/"))
        return url(parts.prefix(base + 1))
    }

    /// The nearest folder, from `folder` upwards, that `ProjectBadge` takes for a project. Home,
    /// "/" and what is above a volume are not looked at, so that they cannot claim everything.
    @concurrent public static func projectRoot(
        of folder: URL, home: URL, badges: ProjectBadgeCache
    ) async -> URL? {
        var parts = folder.lexicalPath.split(separator: "/")[...]
        let homeParts = home.lexicalPath.split(separator: "/")
        let isOnOtherVolume = parts.count >= 2 && parts.first == "Volumes"
        while !parts.isEmpty, parts != homeParts[...], !(isOnOtherVolume && parts.count < 2) {
            if await badges.badge(for: url(parts)) != nil { return url(parts) }
            parts = parts.dropLast()
        }
        return nil
    }

    /// How many components Home or the volume takes.
    private static func baseDepth(of parts: [Substring], home: [Substring]) -> Int {
        if parts.starts(with: home) { return home.count }
        return parts.count >= 2 && parts[0] == "Volumes" ? 2 : 0
    }

    private static func url(_ parts: some Sequence<Substring>) -> URL {
        URL(filePath: "/" + parts.joined(separator: "/"), directoryHint: .isDirectory)
    }
}
