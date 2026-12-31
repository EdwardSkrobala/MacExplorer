import Foundation
import Testing
@testable import ExplorerCore

struct TemplatesTests {
    private let tmp: TempDir
    private let folder: URL

    init() throws {
        tmp = try TempDir()
        folder = tmp.url.appending(path: "a/Templates", directoryHint: .isDirectory)
    }

    @Test func theEnvironmentNamesTheFolder() {
        defer { tmp.remove() }
        #expect(Templates.directory(environment: [:]) == Templates.defaultDirectory)
        #expect(Templates.defaultDirectory.plainPath.hasSuffix("Library/Application Support/MacExplorer/Templates"))
        let other = Templates.directory(environment: ["EXPLORER_TEMPLATES_DIR": folder.plainPath])
        #expect(other.plainPath == folder.plainPath)
    }

    @Test func seedingIsDoneOnceAndListsSortedByName() throws {
        defer { tmp.remove() }
        try Templates.seed(folder)
        #expect(tree(folder) == ["Markdown Document.md", "Rich Text Document.rtf", "Text Document.txt"])
        #expect(folder.appending(path: "Text Document.txt").text == "")
        #expect(folder.appending(path: "Markdown Document.md").text == "# ")
        #expect(folder.appending(path: "Rich Text Document.rtf").text?.hasPrefix("{\\rtf1") == true)

        try FileManager.default.removeItem(at: folder.appending(path: "Text Document.txt"))
        try write("mine", to: folder.appending(path: "Markdown Document.md"))
        try write("", to: folder.appending(path: ".hidden"))
        try write("", to: folder.appending(path: "Agenda 10.txt"))
        try write("", to: folder.appending(path: "Agenda 2.txt"))
        try Templates.seed(folder)

        #expect(folder.appending(path: "Markdown Document.md").text == "mine")
        #expect(try Templates.list(in: folder).map(\.name) == [
            "Agenda 2", "Agenda 10", "Markdown Document", "Rich Text Document",
        ])
    }
}
