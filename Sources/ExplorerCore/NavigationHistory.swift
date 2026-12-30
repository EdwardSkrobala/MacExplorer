import Foundation

extension URL {
    /// The absolute path with `.`, `..`, repeated and trailing slashes removed by text alone.
    /// Unlike `standardizedFileURL` it never reads the disk, so it is safe on the main thread.
    public var lexicalPath: String {
        PathParser.lexicallyNormalized(absoluteURL.path(percentEncoded: false))
    }

    /// Where this is after the folder `old` has moved to `new`; nil if it is not `old` or inside it.
    /// By text alone. "/" never moves.
    public func relocated(from old: URL, to new: URL) -> URL? {
        let path = lexicalPath, from = old.lexicalPath
        guard from != "/", path == from || path.hasPrefix(from + "/") else { return nil }
        return URL(filePath: new.lexicalPath + path.dropFirst(from.count), directoryHint: .isDirectory)
    }
}

/// Back/forward/recent state of one tab. URLs are compared by lexical path.
public struct NavigationHistory: Sendable {
    private static let recentLimit = 10

    public private(set) var current: URL
    /// Most recent first, deduplicated, at most 10, includes `current`.
    public private(set) var recent: [URL]
    public private(set) var backStack: [URL] = []
    public private(set) var forwardStack: [URL] = []

    public init(start: URL) {
        current = start
        recent = [start]
    }

    /// A history as it was before. `current` goes first in `recent` if it is not in it.
    public init(current: URL, back: [URL], forward: [URL], recent: [URL]) {
        self.current = current
        backStack = back
        forwardStack = forward
        self.recent = Array(recent.prefix(Self.recentLimit))
        if !self.recent.contains(where: { $0.lexicalPath == current.lexicalPath }) { replaceCurrent(current) }
    }

    /// Goes to `url` in place of the current folder, which is left out of Back and Forward.
    public mutating func replaceCurrent(_ url: URL) {
        show(url)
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

    /// Rewrites every folder that was in `old`, which has moved to `new`.
    public mutating func relocate(from old: URL, to new: URL) {
        func moved(_ url: URL) -> URL { url.relocated(from: old, to: new) ?? url }
        current = moved(current)
        recent = recent.map(moved)
        backStack = backStack.map(moved)
        forwardStack = forwardStack.map(moved)
    }

    private mutating func show(_ url: URL) {
        current = url
        let path = url.lexicalPath
        recent.removeAll { $0.lexicalPath == path }
        recent.insert(url, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast() }
    }
}
