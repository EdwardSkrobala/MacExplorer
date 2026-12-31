import Foundation

/// Where a folder's list was scrolled to and what was selected in it.
public struct FolderPosition: Equatable, Sendable {
    /// The row at the top of the list, and how far down it the visible area starts.
    public var topRow: URL?
    public var offset: Double
    public var selection: [URL]

    public init(topRow: URL?, offset: Double, selection: [URL]) {
        self.topRow = topRow
        self.offset = offset
        self.selection = selection
    }

    /// Without what is not in `listed` any more. Compared by lexical path.
    public func restricted(to listed: [URL]) -> FolderPosition {
        let paths = Set(listed.map(\.lexicalPath))
        return FolderPosition(
            topRow: topRow.flatMap { paths.contains($0.lexicalPath) ? $0 : nil }, offset: offset,
            selection: selection.filter { paths.contains($0.lexicalPath) }
        )
    }

    func relocated(from old: URL, to new: URL) -> FolderPosition {
        func moved(_ url: URL) -> URL { url.relocated(from: old, to: new) ?? url }
        return FolderPosition(topRow: topRow.map(moved), offset: offset, selection: selection.map(moved))
    }
}

/// The last position in each of the 200 folders used last, for this session. For folders reached
/// other than by Back and Forward, whose entries in `NavigationHistory` have their own.
public struct PositionMemory: Sendable {
    private var positions = LRU<String, FolderPosition>(limit: 200)

    public init() {}

    public mutating func remember(_ position: FolderPosition, for folder: URL) {
        positions.set(position, for: folder.lexicalPath)
    }

    public mutating func position(for folder: URL) -> FolderPosition? {
        positions.value(for: folder.lexicalPath)
    }
}
