import CoreGraphics
import Foundation

/// All windows and their tabs, and what was recently closed, as kept across launches. A missing
/// folder is dealt with per tab by `WindowState.resolveFolder`.
public struct WorkspaceState: Codable, Equatable, Sendable {
    public struct Window: Codable, Equatable, Sendable {
        public var tabs: TabModel
        /// In screen coordinates.
        public var frame: CGRect?

        public init(tabs: TabModel, frame: CGRect? = nil) {
            self.tabs = tabs
            self.frame = frame
        }
    }

    /// 2 added split tabs; 1 is still read.
    private static let version = 2
    /// A larger file is not read, so that it cannot delay the launch.
    public static let sizeLimit = 1024 * 1024

    public static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "MacExplorer/Workspace.json", directoryHint: .notDirectory)
    }

    /// Back to front: the last is frontmost. None is empty.
    public var windows: [Window]
    public var recentlyClosed: ClosedItemsStore

    public init(windows: [Window] = [], recentlyClosed: ClosedItemsStore = ClosedItemsStore()) {
        self.windows = windows.filter { !$0.tabs.tabs.isEmpty }
        self.recentlyClosed = recentlyClosed
    }

    private struct Stored: Codable {
        var version: Int
        var state: WorkspaceState
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // A frame that is not finite is the only thing that could fail.
        return (try? encoder.encode(Stored(version: Self.version, state: self))) ?? Data()
    }

    /// Nil if the data is corrupt, too large or of another version.
    public static func decode(_ data: Data) -> WorkspaceState? {
        guard data.count <= sizeLimit, let stored = try? JSONDecoder().decode(Stored.self, from: data),
              (1...version).contains(stored.version)
        else { return nil }
        return WorkspaceState(windows: stored.state.windows, recentlyClosed: stored.state.recentlyClosed)
    }

    /// Nil also if there is no file. Touches the filesystem: never call on the main thread.
    public static func load(from file: URL) -> WorkspaceState? {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= sizeLimit,
              let data = try? Data(contentsOf: file)
        else { return nil }
        return decode(data)
    }

    /// Atomic. Touches the filesystem: never call on the main thread.
    public func save(to file: URL) throws {
        let data = encoded()
        guard !data.isEmpty else { throw CocoaError(.coderInvalidValue) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
