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
        let path = folder.lexicalPath
        guard let stamp = modificationStamp(folder) else { return nil }
        if let entry = found.value(for: path), entry.stamp == stamp { return entry.badge }
        let badge = await ProjectBadge.detect(in: folder)
        found.set((stamp, badge), for: path)
        return badge
    }

    public func removeAll() { found.removeAll() }
}
