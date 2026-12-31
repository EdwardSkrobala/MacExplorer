import Foundation

public enum SortKey: String, Sendable, Codable, CaseIterable {
    case name, dateModified, kind, size, dateCreated, dateAdded, fileExtension, tags
}

public struct FileSortDescriptor: Sendable, Codable, Equatable {
    public var key: SortKey
    public var ascending: Bool
    public var foldersFirst: Bool

    public init(key: SortKey, ascending: Bool, foldersFirst: Bool) {
        self.key = key
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }

    public static let `default` = FileSortDescriptor(key: .name, ascending: true, foldersFirst: true)
}

extension Array where Element == FileItem {
    public func sorted(by d: FileSortDescriptor) -> [FileItem] {
        sorted { a, b in
            // Folders stay on top in both directions.
            if d.foldersFirst, a.isDirectory != b.isDirectory { return a.isDirectory }

            // Like Finder, a missing value sorts last in both directions.
            let aMissing = a.lacks(d.key)
            if aMissing != b.lacks(d.key) { return !aMissing }

            var order: ComparisonResult = switch d.key {
            case .name: .orderedSame
            case .dateModified: compareValues(a.dateModified, b.dateModified)
            case .kind: a.kind.localizedStandardCompare(b.kind)
            case .size: compareValues(a.size, b.size)
            case .dateCreated: compareValues(a.dateCreated, b.dateCreated)
            case .dateAdded: compareValues(a.dateAdded, b.dateAdded)
            case .fileExtension: a.fileExtension.localizedStandardCompare(b.fileExtension)
            case .tags: a.tagText.localizedStandardCompare(b.tagText)
            }
            if order == .orderedSame { order = a.name.localizedStandardCompare(b.name) }
            // Display names can collide (hidden extensions); keep the order stable across listings.
            if order == .orderedSame { order = a.url.path.compare(b.url.path) }
            return order == (d.ascending ? .orderedAscending : .orderedDescending)
        }
    }
}

extension FileItem {
    public var tagText: String { tags.map(\.name).joined(separator: ", ") }

    /// Whether there is no value to sort by.
    fileprivate func lacks(_ key: SortKey) -> Bool {
        switch key {
        case .name, .kind: false
        case .dateModified: dateModified == nil
        case .size: size == nil
        case .dateCreated: dateCreated == nil
        case .dateAdded: dateAdded == nil
        case .fileExtension: fileExtension.isEmpty
        case .tags: tags.isEmpty
        }
    }
}

/// `.orderedSame` if either is nil; one-sided nils are handled before direction applies.
private func compareValues<T: Comparable>(_ a: T?, _ b: T?) -> ComparisonResult {
    guard let a, let b else { return .orderedSame }
    return a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
}
