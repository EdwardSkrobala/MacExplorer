import Foundation
import Testing
import ExplorerCore

private func item(
    _ name: String,
    folder: Bool = false,
    size: Int64? = nil,
    modified: TimeInterval? = nil,
    kind: String = "Document"
) -> FileItem {
    FileItem(
        url: URL(filePath: "/x/\(name)"), name: name, isDirectory: folder, isPackage: false,
        isHidden: false, isSymlink: false, isBrokenSymlink: false, size: size,
        dateModified: modified.map { Date(timeIntervalSince1970: $0) }, dateCreated: nil, kind: kind
    )
}

private func names(_ items: [FileItem], _ key: SortKey, ascending: Bool = true, foldersFirst: Bool = true) -> [String] {
    items.sorted(by: FileSortDescriptor(key: key, ascending: ascending, foldersFirst: foldersFirst)).map(\.name)
}

@Suite struct SortingTests {
    @Test func naturalNameOrder() {
        #expect(names([item("file10"), item("file2")], .name) == ["file2", "file10"])
    }

    @Test func defaultDescriptor() {
        #expect(FileSortDescriptor.default == FileSortDescriptor(key: .name, ascending: true, foldersFirst: true))
    }

    @Test func foldersFirst() {
        let items = [item("a"), item("z", folder: true)]
        #expect(names(items, .name) == ["z", "a"])
        #expect(names(items, .name, ascending: false) == ["z", "a"])
    }

    @Test func foldersFirstOff() {
        #expect(names([item("z", folder: true), item("a")], .name, foldersFirst: false) == ["a", "z"])
    }

    @Test func descendingSize() {
        let items = [item("small", size: 1), item("big", size: 100), item("mid", size: 10)]
        #expect(names(items, .size, ascending: false) == ["big", "mid", "small"])
    }

    @Test func nilDatesLast() {
        let items = [item("none"), item("new", modified: 200), item("old", modified: 100)]
        #expect(names(items, .dateModified) == ["old", "new", "none"])
    }

    @Test func kindThenName() {
        let items = [item("b", kind: "Text"), item("c", kind: "Image"), item("a", kind: "Text")]
        #expect(names(items, .kind) == ["c", "a", "b"])
    }

    @Test func oddNamesSortLikeFinder() {
        let odd = ["z", "e\u{301}cole", "🙂.txt", ".x", "eclair", "file10", "file2"]
        let expected = odd.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let sorted = names(odd.map { item($0) }, .name)
        #expect(sorted.map { Array($0.unicodeScalars) } == expected.map { Array($0.unicodeScalars) })
    }

    @Test func descendingDateWithNil() {
        let items = [
            item("old", modified: 100), item("none"), item("new", modified: 200),
            item("dir", folder: true),
        ]
        // Folders stay on top. Like Finder, nil sorts last in both directions.
        #expect(names(items, .dateModified, ascending: false) == ["dir", "new", "old", "none"])
    }

    @Test func nilSizeLastInBothDirections() {
        let items = [item("small", size: 1), item("none"), item("big", size: 100)]
        #expect(names(items, .size) == ["small", "big", "none"])
        #expect(names(items, .size, ascending: false) == ["big", "small", "none"])
    }
}
