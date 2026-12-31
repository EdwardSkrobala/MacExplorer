import AppKit
import ExplorerCore
import Foundation
import Testing
@testable import ExplorerApp

@Suite @MainActor struct OperationUITests {
    private func url(_ path: String) -> URL { URL(filePath: path) }

    private func progress(bytes: (Int64, Int64), items: (Int, Int), eta: TimeInterval?) -> OperationProgress {
        OperationProgress(
            completedBytes: bytes.0, totalBytes: bytes.1, completedItems: items.0, totalItems: items.1,
            currentName: "", eta: eta
        )
    }

    @Test func titlesNameWhatIsDone() {
        #expect(ProgressText.title(.copy([url("/t/a"), url("/t/b")], to: url("/t/Photos"))) == "Copying 2 items to Photos")
        #expect(ProgressText.title(.duplicate([url("/t/a.txt")])) == "Duplicating \u{201C}a.txt\u{201D}")
        #expect(ProgressText.title(.createFolder(in: url("/t"), name: nil)) == "Working\u{2026}")
    }

    @Test func detailCountsBytesOrElseItems() {
        let bytes = ProgressText.detail(progress(bytes: (1_200_000_000, 4_000_000_000), items: (0, 1), eta: 120))
        #expect(bytes == "\(Formatters.size(bytes: 1_200_000_000)) of \(Formatters.size(bytes: 4_000_000_000)) "
            + "\u{2014} About 2 minutes")
        #expect(ProgressText.detail(progress(bytes: (0, 0), items: (3, 10), eta: nil)) == "3 of 10 items")
        #expect(ProgressText.detail(progress(bytes: (0, 0), items: (0, 0), eta: nil)) == "")
        #expect(ProgressText.fraction(progress(bytes: (0, 0), items: (0, 0), eta: nil)) == nil)
    }

    @Test func timeLeftIsRounded() {
        #expect(ProgressText.remaining(2) == "A few seconds")
        #expect(ProgressText.remaining(32) == "About 30 seconds")
        #expect(ProgressText.remaining(70) == "About 1 minute")
        #expect(ProgressText.remaining(7300) == "About 2 hours")
    }

    @Test func conflictCheckboxCountsOnlyWhatIsKnown() {
        #expect(ConflictSheet.applyToAllTitle(remaining: 3) == "Do this for all remaining conflicts (3 remaining items)")
        #expect(ConflictSheet.applyToAllTitle(remaining: 0) == "Do this for all remaining conflicts")
    }

    private func previews(_ names: [String], _ mode: RenameMode, existing: Set<String>) -> [RenamePreview] {
        let items = names.map {
            FileItem(
                url: url("/t/\($0)"), name: $0, isDirectory: false, isPackage: false, isHidden: false,
                isSymlink: false, isBrokenSymlink: false, size: 0, dateModified: nil, dateCreated: nil, kind: ""
            )
        }
        return RenamePlan.preview(items: items, mode: mode, existingNames: existing, caseInsensitive: true)
    }

    @Test func renameNeedsAChangeAndNoProblem() {
        let names = ["ax.txt", "b.txt"]
        let some = previews(names, .replace(find: "x", with: "y", caseSensitive: false), existing: Set(names))
        #expect(BatchRenameSheet.canApply(some))
        let none = previews(names, .replace(find: "q", with: "y", caseSensitive: false), existing: Set(names))
        #expect(!BatchRenameSheet.canApply(none))
        let taken = previews(names, .replace(find: "x", with: "y", caseSensitive: false), existing: ["ay.txt"])
        #expect(!BatchRenameSheet.canApply(taken))
    }

    @Test func problemsAreRedAndWarningsAmber() throws {
        let bad = previews(["a.txt"], .add(text: ":", position: .after), existing: [])
        #expect(try #require(BatchRenameSheet.note(bad[0])).1 == .systemRed)
        let hidden = previews(["a.txt"], .add(text: ".", position: .before), existing: [])
        #expect(try #require(BatchRenameSheet.note(hidden[0])).1 == .systemOrange)
        #expect(BatchRenameSheet.canApply(hidden))
        let fine = previews(["a.txt"], .add(text: "1", position: .after), existing: [])
        #expect(BatchRenameSheet.note(fine[0]) == nil)
    }

    @Test func cancellingARunIsRemembered() {
        let run = OperationRun(title: "", window: NSWindow())
        run.cancel()
        #expect(run.isCancelled)
    }

    @Test func uiTestSettingsNeedUITestMode() {
        let env = ["EXPLORER_UI_COPY_RATE": "10", "EXPLORER_TEMPLATES_DIR": "/tmp/mine"]
        let plain = LaunchOptions.parse([], env: env)
        #expect(plain.copyRate == nil)
        #expect(plain.templatesDirectory == Templates.defaultDirectory)
        let test = LaunchOptions.parse([], env: env.merging(["EXPLORER_UI_TEST": "1"]) { $1 })
        #expect(test.copyRate == 10)
        #expect(test.templatesDirectory.lastPathComponent == "mine")
        let unnamed = LaunchOptions.parse([], env: ["EXPLORER_UI_TEST": "1"])
        #expect(unnamed.templatesDirectory != Templates.defaultDirectory)
    }

    @Test func aPutAwayWindowStillTakesTheQuestion() {
        func shown(_ window: Bool, visible: Bool = false, mini: Bool = false, hidden: Bool = false)
            -> OperationAlert.Presentation {
            OperationAlert.presentation(
                hasWindow: window, isVisible: visible, isMiniaturized: mini, isAppHidden: hidden
            )
        }
        #expect(shown(true, visible: true) == .sheet)
        #expect(shown(true, mini: true) == .sheet)
        #expect(shown(true, hidden: true) == .sheet)
        // Closed, or gone: asked without a window, never answered for the user.
        #expect(shown(true) == .appModal)
        #expect(shown(false, hidden: true) == .appModal)
    }

    @Test func onlyTheTextTemplateIsRenamed() {
        #expect(TemplatesMenu.newName(for: url("/t/Text Document.txt")) == "New Text Document.txt")
        #expect(TemplatesMenu.newName(for: url("/t/Markdown Document.md")) == nil)
    }

    @Test func theAppOutlivesItsWindowAndAsksToStopByCount() {
        let delegate = AppDelegate(options: LaunchOptions.parse([], env: ["EXPLORER_UI_TEST": "1"]))
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        #expect(AppDelegate.quitQuestion(1) == "Stop 1 operation and quit?")
        #expect(AppDelegate.quitQuestion(2) == "Stop 2 operations and quit?")
    }

    @Test func aClosedWindowIsToldFromOneOutOfSight() {
        let window = BrowserWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        #expect(!window.isClosed)
        window.close()
        #expect(window.isClosed)
    }

    @Test func archiveOperationsSayWhatTheyDo() {
        #expect(ProgressText.title(.compress([url("/t/a"), url("/t/b")], format: .zip)) == "Compressing 2 items")
        #expect(ProgressText.title(.extract(url("/t/a.zip"))) == "Extracting \u{201C}a.zip\u{201D}")
        let unknown = OperationProgress(
            completedBytes: 0, totalBytes: 100, completedItems: 0, totalItems: 1, currentName: "", eta: nil,
            isIndeterminate: true
        )
        #expect(ProgressText.fraction(unknown) == nil)
        #expect(ProgressText.detail(unknown) == Formatters.size(bytes: 100))
    }
}
