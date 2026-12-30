import Foundation

extension URL {
    /// The absolute path with `.`, `..`, repeated and trailing slashes removed by text alone.
    /// Unlike `standardizedFileURL` it never reads the disk, so it is safe on the main thread.
    public var lexicalPath: String {
        PathParser.lexicallyNormalized(absoluteURL.path(percentEncoded: false))
    }
}

/// Back/forward/recent state of one tab. URLs are compared by lexical path.
public struct NavigationHistory: Sendable {
    private static let recentLimit = 10

    public private(set) var current: URL
    /// Most recent first, deduplicated, at most 10, includes `current`.
    public private(set) var recent: [URL]
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []

    public init(start: URL) {
        current = start
        recent = [start]
    }

    public var canGoBack: Bool { !backStack.isEmpty }
    public var canGoForward: Bool { !forwardStack.isEmpty }
    public var canGoUp: Bool { Self.parent(of: current) != nil }

    /// No-op if `url` is the current folder.
    public mutating func visit(_ url: URL) {
        guard url.lexicalPath != current.lexicalPath else { return }
        backStack.append(current)
        forwardStack.removeAll()
        show(url)
    }

    public mutating func goBack() -> URL? {
        guard let url = backStack.popLast() else { return nil }
        forwardStack.append(current)
        show(url)
        return url
    }

    public mutating func goForward() -> URL? {
        guard let url = forwardStack.popLast() else { return nil }
        backStack.append(current)
        show(url)
        return url
    }

    public mutating func goUp() -> URL? {
        guard let parent = Self.parent(of: current) else { return nil }
        visit(parent)
        return parent
    }

    /// Nil for "/".
    public static func parent(of url: URL) -> URL? {
        let path = url.lexicalPath
        return path == "/" ? nil : URL(filePath: path, directoryHint: .isDirectory).deletingLastPathComponent()
    }

    private mutating func show(_ url: URL) {
        current = url
        let path = url.lexicalPath
        recent.removeAll { $0.lexicalPath == path }
        recent.insert(url, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast() }
    }
}
