import AppKit
import ExplorerCore
import Foundation
import Testing
@testable import ExplorerApp

@Suite @MainActor struct SelectionSizerTests {
    private func item(_ name: String, folder: Bool = false, size: Int64? = nil, modified: Date? = nil) -> FileItem {
        FileItem(
            url: URL(filePath: "/nowhere/\(name)"), name: name, isDirectory: folder, isPackage: false,
            isHidden: false, isSymlink: false, isBrokenSymlink: false, size: size, dateModified: modified,
            dateCreated: nil, kind: ""
        )
    }

    /// A running sum says "Calculating…" first, so each of those is one sum started.
    @Test func newMetadataDoesNotRestartASum() {
        let sizer = SelectionSizer()
        var texts: [String] = []
        sizer.onChange = { texts.append($0) }
        defer { sizer.cancel() }

        sizer.show([item("d", folder: true), item("f")], isUsers: true)
        // The metadata pass, then the folder's date changing.
        sizer.show([item("d", folder: true), item("f", size: 1)], isUsers: true)
        sizer.show([item("d", folder: true, modified: .now), item("f", size: 1)], isUsers: true)
        #expect(texts == ["2 items selected  Calculating…"])

        // A selected file that has grown is part of the total.
        sizer.show([item("d", folder: true), item("f", size: 2)], isUsers: true)
        #expect(texts.count == 2)

        sizer.show([item("d", folder: true)], isUsers: true)
        #expect(texts.last == "1 item selected  Calculating…")
        #expect(texts.count == 3)
    }

    @Test func filesAloneAreWordedWithTheirNewSizes() {
        let sizer = SelectionSizer()
        var text = ""
        sizer.onChange = { text = $0 }

        sizer.show([item("f", size: 1)], isUsers: false)
        sizer.show([item("f", size: 5)], isUsers: false)
        #expect(text == "1 item selected  5 bytes")
    }

    @Test func anItemCountOfNothingIsBlank() {
        let bar = StatusBarView()
        let label = bar.subviews.first { $0.accessibilityIdentifier() == "statusItems" } as? NSTextField
        bar.showItemCount(0)
        #expect(label?.stringValue == "0 items")
        bar.showItemCount(nil)
        #expect(label?.stringValue == "")
    }
}
