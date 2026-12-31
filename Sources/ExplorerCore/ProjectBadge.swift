import Foundation

/// The kind of project a folder holds, told by what is directly in it. In order of priority.
public enum ProjectBadge: String, Sendable, CaseIterable {
    case git, terraform, docker, node, swift, rust, go, python, java, ruby, xcode

    /// For the Kind column.
    public var kindText: String {
        let project = switch self {
        case .git: "Git repository"
        case .terraform: "Terraform project"
        case .docker: "Docker project"
        case .node: "Node.js project"
        case .swift: "Swift package"
        case .rust: "Rust project"
        case .go: "Go module"
        case .python: "Python project"
        case .java: "Java project"
        case .ruby: "Ruby project"
        case .xcode: "Xcode project"
        }
        return "Folder — \(project)"
    }

    private func matches(_ name: String) -> Bool {
        switch self {
        case .git: name == ".git"
        case .terraform: name.hasSuffix(".tf")
        case .docker: ["Dockerfile", "compose.yml", "compose.yaml", "docker-compose.yml", "docker-compose.yaml"]
            .contains(name)
        case .node: name == "package.json"
        case .swift: name == "Package.swift"
        case .rust: name == "Cargo.toml"
        case .go: name == "go.mod"
        case .python: ["pyproject.toml", "requirements.txt", "setup.py"].contains(name)
        case .java: ["pom.xml", "build.gradle", "build.gradle.kts"].contains(name)
        case .ruby: name == "Gemfile"
        case .xcode: name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace")
        }
    }

    public static func detect(names: [String]) -> ProjectBadge? {
        allCases.first { badge in names.contains(where: badge.matches) }
    }

    /// False where merely listing a folder the user has not gone into would raise a privacy
    /// prompt. By text alone. Folders inside Documents and the like are fine: the user went there.
    public static func mayDetect(in folder: URL, home: URL = .homeDirectory) -> Bool {
        let path = folder.lexicalPath, home = home.lexicalPath
        let library = home + "/Library"
        if ["Desktop", "Documents", "Downloads", ".Trash"].contains(where: { path == home + "/" + $0 }) {
            return false
        }
        if path == library || path.hasPrefix(library + "/") { return false }
        // Another volume's root.
        return !(path.hasPrefix("/Volumes/") && path.split(separator: "/").count == 2)
    }

    /// Looks one level deep; nil too for what cannot be read.
    @concurrent public static func detect(in folder: URL) async -> ProjectBadge? {
        detect(names: (try? FileManager.default.contentsOfDirectory(atPath: folder.lexicalPath)) ?? [])
    }
}

/// Badges as found, each kept until its folder's modification date changes.
public actor ProjectBadgeCache {
    private var found = LRU<String, (stamp: Date, badge: ProjectBadge?)>(limit: 2000)

    public init() {}

    public func badge(for folder: URL) async -> ProjectBadge? {
        guard ProjectBadge.mayDetect(in: folder) else { return nil }
        let path = folder.lexicalPath
        var info = stat()
        // A cloud folder not yet downloaded would be fetched by listing it.
        guard stat(path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        let stamp = Date(
            timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        )
        if let entry = found.value(for: path), entry.stamp == stamp { return entry.badge }
        let badge = await ProjectBadge.detect(in: folder)
        found.set((stamp, badge), for: path)
        return badge
    }

    public func removeAll() { found.removeAll() }
}
