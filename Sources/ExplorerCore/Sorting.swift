import Foundation

public enum SortKey: String, Sendable, Codable, CaseIterable {
    case name, dateModified, kind, size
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

            var order: ComparisonResult = switch d.key {
            case .name: .orderedSame
            case .dateModified: compareNilLast(a.dateModified, b.dateModified)
            case .kind: a.kind.localizedStandardCompare(b.kind)
            case .size: compareNilLast(a.size, b.size)
            }
            if order == .orderedSame { order = a.name.localizedStandardCompare(b.name) }
            // Display names can collide (hidden extensions); keep the order stable across listings.
            if order == .orderedSame { order = a.url.path.compare(b.url.path) }
            return order == (d.ascending ? .orderedAscending : .orderedDescending)
        }
    }
}

private func compareNilLast<T: Comparable>(_ a: T?, _ b: T?) -> ComparisonResult {
    switch (a, b) {
    case let (a?, b?): a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    case (nil, nil): .orderedSame
    case (nil, _): .orderedDescending
    case (_, nil): .orderedAscending
    }
}
