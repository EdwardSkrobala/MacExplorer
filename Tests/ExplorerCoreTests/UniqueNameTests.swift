import Foundation
import Testing
@testable import ExplorerCore

struct UniqueNameTests {
    private func next(
        _ name: String, _ style: UniqueName.Style, _ existing: Set<String>,
        caseInsensitive: Bool = true, isDirectory: Bool = false
    ) -> String {
        UniqueName.next(
            for: name, in: URL(filePath: "/tmp"), style: style, caseInsensitive: caseInsensitive,
            existing: existing, isDirectory: isDirectory
        )
    }

    @Test func newItems() {
        #expect(next("New folder", .newItem, []) == "New folder")
        #expect(next("New folder", .newItem, ["New folder"]) == "New folder (2)")
        #expect(next("New folder", .newItem, ["New folder", "New folder (2)"]) == "New folder (3)")
        #expect(next("New folder", .newItem, ["New folder", "New folder (3)"]) == "New folder (2)")
        #expect(next("New Text Document.txt", .newItem, ["New Text Document.txt"]) == "New Text Document (2).txt")
    }

    @Test func copies() {
        #expect(next("Name.ext", .copySuffix, ["Name.ext"]) == "Name - Copy.ext")
        #expect(next("Name.ext", .copySuffix, ["Name.ext", "Name - Copy.ext"]) == "Name - Copy (2).ext")
        #expect(next("Name - Copy.ext", .copySuffix, ["Name - Copy.ext"]) == "Name - Copy - Copy.ext")
    }

    @Test func keepBoth() {
        #expect(next("Name.ext", .keepBoth, ["Name.ext"]) == "Name (2).ext")
        #expect(next("Name.ext", .keepBoth, ["Name.ext", "Name (2).ext"]) == "Name (3).ext")
    }

    @Test func extensions() {
        #expect(next("README", .keepBoth, ["README"]) == "README (2)")
        #expect(next("a.tar.gz", .keepBoth, ["a.tar.gz"]) == "a.tar (2).gz")
        #expect(next(".gitignore", .keepBoth, [".gitignore"]) == ".gitignore (2)")
        #expect(next(".a.txt", .copySuffix, [".a.txt"]) == ".a - Copy.txt")
        #expect(next("trailing.", .keepBoth, ["trailing."]) == "trailing. (2)")
        #expect(next("Mr. Smith", .keepBoth, ["Mr. Smith"]) == "Mr. Smith (2)")
        #expect(next("v1.2", .copySuffix, ["v1.2"], isDirectory: true) == "v1.2 - Copy")
    }

    @Test func caseSensitivity() {
        #expect(next("a.txt", .keepBoth, ["A.TXT"]) == "a (2).txt")
        #expect(next("a.txt", .keepBoth, ["A.TXT"], caseInsensitive: false) == "a.txt")
        #expect(next("a.txt", .keepBoth, ["a.txt", "A (2).txt"]) == "a (3).txt")
    }

    @Test func longNamesStayWithinTheLimit() {
        let name = String(repeating: "a", count: 251) + ".txt"
        let result = next(name, .copySuffix, [name])
        #expect(result.utf8.count == 255)
        #expect(result.hasSuffix(" - Copy.txt"))
    }
}
