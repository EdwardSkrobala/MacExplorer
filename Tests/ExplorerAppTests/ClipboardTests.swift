import AppKit
@testable import ExplorerCore
import Testing
@testable import ExplorerApp

@Suite @MainActor struct ClipboardTests {
    private let urls = [URL(filePath: "/tmp/mx/a.txt"), URL(filePath: "/tmp/mx/b c.txt")]

    private func controller() -> PasteboardController {
        PasteboardController(pasteboard: .withUniqueName())
    }

    @Test func copiedFilesAreReadBackWithTheirNamesAsText() {
        let clipboard = controller()
        defer { clipboard.pasteboard.releaseGlobally() }
        #expect(!clipboard.hasFiles)
        clipboard.copy(urls)
        #expect(clipboard.hasFiles)
        #expect(clipboard.fileURLs.map(\.path) == urls.map(\.path))
        #expect(clipboard.pasteboard.pasteboardItems?.count == 2)
        #expect(clipboard.pasteboard.string(forType: .string) == "a.txt\nb c.txt")
        #expect(!clipboard.isCutPending)
    }

    @Test func aCutEndsWhenSomethingElseIsWritten() {
        let clipboard = controller()
        defer { clipboard.pasteboard.releaseGlobally() }
        var changes = 0
        clipboard.onCutChange = { changes += 1 }
        clipboard.cut(urls)
        #expect(clipboard.isCutPending)
        #expect(clipboard.isCut(urls[0]))
        // As another app's Copy would.
        clipboard.pasteboard.clearContents()
        clipboard.pasteboard.setString("other", forType: .string)
        #expect(!clipboard.isCutPending)
        #expect(!clipboard.isCut(urls[0]))
        #expect(changes == 2)
    }

    /// A paste moves only the very files that were cut, not whatever it has read.
    @Test func filesWrittenByAnotherAreNotTheCutOnes() {
        let clipboard = controller()
        defer { clipboard.pasteboard.releaseGlobally() }
        clipboard.cut([urls[0]])
        #expect(clipboard.cutMatches([urls[0]]))
        #expect(!clipboard.cutMatches([urls[1]]))
        clipboard.pasteboard.clearContents()
        clipboard.pasteboard.writeObjects([PasteboardController.item(for: urls[1])])
        #expect(!(clipboard.isCutPending && clipboard.cutMatches(clipboard.fileURLs)))
    }

    @Test func copyingEndsACut() {
        let clipboard = controller()
        defer { clipboard.pasteboard.releaseGlobally() }
        clipboard.cut(urls)
        clipboard.copy([urls[0]])
        #expect(!clipboard.isCutPending)
    }

    private func item(_ path: String, directory: Bool) -> FileItem {
        FileItem(
            url: URL(filePath: path), name: URL(filePath: path).lastPathComponent, isDirectory: directory,
            isPackage: false, isHidden: false, isSymlink: false, isBrokenSymlink: false, size: nil, dateModified: nil, dateCreated: nil,
            dateAdded: nil, kind: ""
        )
    }

    @Test func pasteGoesIntoTheOneSelectedFolder() {
        let current = URL(filePath: "/tmp/mx")
        let folder = item("/tmp/mx/folder", directory: true)
        let file = item("/tmp/mx/a.txt", directory: false)
        func destination(_ selected: [FileItem], users: Bool = true, sources: [URL] = [], move: Bool = false) -> String {
            PasteboardController.destination(
                selected: selected, isUsers: users, current: current, sources: sources, isMove: move
            ).path
        }
        #expect(destination([folder]) == "/tmp/mx/folder")
        #expect(destination([folder], users: false) == "/tmp/mx")
        #expect(destination([file]) == "/tmp/mx")
        #expect(destination([folder, file]) == "/tmp/mx")
        #expect(destination([]) == "/tmp/mx")
        // Copied and still selected: the copy goes beside it. Cut: it is left to be refused.
        #expect(destination([folder], sources: [folder.url]) == "/tmp/mx")
        #expect(destination([folder], sources: [folder.url], move: true) == "/tmp/mx/folder")
    }

    @Test func pastingIntoTheSourceFolderNamesACopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: "mx-paste-\(UUID().uuidString)", directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "a.txt")
        try Data("a".utf8).write(to: file)

        let result = await UndoJournal().perform(
            .copy([file], to: directory), using: FileOperationQueue(),
            conflicts: { _ in (.skip, false) }, errors: { _ in (.cancel, false) }, started: { _ in }
        )
        #expect(result.created.map(\.lastPathComponent) == ["a - Copy.txt"])
    }

    /// Cut and pasted as ⌘V does it, with a folder standing in for the home folder.
    @Test func cutAndPasteOfAHomeFolderMovesNothing() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "mx-home-\(UUID().uuidString)", directoryHint: .isDirectory
        )
        let home = root.appending(path: "home", directoryHint: .isDirectory)
        let documents = home.appending(path: "Documents", directoryHint: .isDirectory)
        let destination = root.appending(path: "to", directoryHint: .isDirectory)
        for folder in [documents, destination] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = documents.appending(path: "kept.txt")
        try Data("kept".utf8).write(to: kept)

        let clipboard = controller()
        defer { clipboard.pasteboard.releaseGlobally() }
        clipboard.cut([documents])
        #expect(clipboard.isCutPending)
        let result = await UndoJournal().perform(
            .move(clipboard.fileURLs, to: destination),
            using: FileOperationQueue(allowClone: true, hooks: EngineHooks(home: home.lexicalPath)),
            conflicts: { _ in (.skip, false) }, errors: { _ in (.skip, false) }, started: { _ in }
        )
        #expect(result.errors.count == 1)
        #expect(result.created.isEmpty)
        #expect(FileManager.default.fileExists(atPath: kept.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    @Test func theTerminalIsTheChosenOneOrElseTerminal() {
        var launcher = TerminalLauncher(configured: { nil }, applicationURL: { _ in nil })
        #expect(launcher.bundleID == "com.apple.Terminal")
        launcher.configured = { "" }
        #expect(launcher.bundleID == "com.apple.Terminal")
        launcher.configured = { "com.mitchellh.ghostty" }
        #expect(launcher.bundleID == "com.mitchellh.ghostty")
    }

    @Test func aMissingTerminalIsAnError() throws {
        let launcher = TerminalLauncher(configured: { "com.example.missing" }, applicationURL: { _ in nil })
        #expect(throws: TerminalLauncher.NotInstalled.self) { try launcher.resolve() }
        var told: String?
        launcher.open(URL(filePath: "/tmp")) { told = $0 }
        #expect(told?.contains("com.example.missing") == true)
    }

    @Test func clipboardKeysStayWithText() throws {
        var ran: [Command] = []
        let dispatcher = CommandDispatcher(bindings: .defaults)
        for command in Command.allCases { dispatcher.handlers[command] = { ran.append(command) } }
        func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ))
        }
        let events = [
            try key(8, "c", .command), try key(7, "x", .command), try key(9, "v", .command),
            try key(9, "v", [.command, .option]), try key(34, "i", [.command, .control]),
        ]
        for event in events { #expect(!dispatcher.handle(event, firstResponderIsTextInput: true)) }
        for event in events { #expect(dispatcher.handle(event, firstResponderIsTextInput: false)) }
        #expect(ran == [.copy, .cut, .paste, .pasteMove, .invertSelection])
    }
}
