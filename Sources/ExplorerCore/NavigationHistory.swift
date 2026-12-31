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
    /// What was left in each entry of the stacks, in step with them.
    private var backPositions: [FolderPosition?] = []
    private var forwardPositions: [FolderPosition?] = []
    /// Where the current entry was left, if it was reached by Back or Forward.
    public private(set) var entryPosition: FolderPosition?

    public init(start: URL) {
        current = start
        recent = [start]
    }

    /// A history as it was before. `current` goes first in `recent` if it is not in it.
    public init(current: URL, back: [URL], forward: [URL], recent: [URL]) {
        self.current = current
        backStack = back
        forwardStack = forward
        backPositions = back.map { _ in nil }
        forwardPositions = forward.map { _ in nil }
        self.recent = Array(recent.prefix(Self.recentLimit))
        if !self.recent.contains(where: { $0.lexicalPath == current.lexicalPath }) { replaceCurrent(current) }
    }

    /// Goes to `url` in place of the current folder, which is left out of Back and Forward.
    public mutating func replaceCurrent(_ url: URL) {
        entryPosition = nil
        show(url)
    }

    public var canGoBack: Bool { !backStack.isEmpty }
    public var canGoForward: Bool { !forwardStack.isEmpty }
    public var canGoUp: Bool { Self.parent(of: current) != nil }

    /// No-op if `url` is the current folder. `leaving` is the position in the folder left, for
    /// Back to restore; so too for the other moves.
    public mutating func visit(_ url: URL, leaving: FolderPosition? = nil) {
        guard url.lexicalPath != current.lexicalPath else { return }
        backStack.append(current)
        backPositions.append(leaving)
        forwardStack.removeAll()
        forwardPositions.removeAll()
        entryPosition = nil
        show(url)
    }

    public mutating func goBack(leaving: FolderPosition? = nil) -> URL? {
        guard let url = backStack.popLast() else { return nil }
        forwardStack.append(current)
        forwardPositions.append(leaving)
        entryPosition = backPositions.popLast() ?? nil
        show(url)
        return url
    }

    public mutating func goForward(leaving: FolderPosition? = nil) -> URL? {
        guard let url = forwardStack.popLast() else { return nil }
        backStack.append(current)
        backPositions.append(leaving)
        entryPosition = forwardPositions.popLast() ?? nil
        show(url)
        return url
    }

    public mutating func goUp(leaving: FolderPosition? = nil) -> URL? {
        guard let parent = Self.parent(of: current) else { return nil }
        visit(parent, leaving: leaving)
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
        backPositions = backPositions.map { $0?.relocated(from: old, to: new) }
        forwardPositions = forwardPositions.map { $0?.relocated(from: old, to: new) }
        entryPosition = entryPosition?.relocated(from: old, to: new)
    }

    private mutating func show(_ url: URL) {
        current = url
        let path = url.lexicalPath
        recent.removeAll { $0.lexicalPath == path }
        recent.insert(url, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast() }
    }
}
