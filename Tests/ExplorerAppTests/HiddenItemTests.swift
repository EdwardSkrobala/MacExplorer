import AppKit
import ExplorerCore
import Testing

@testable import ExplorerApp

@MainActor @Suite struct HiddenItemTests {
    private func item(_ name: String, hidden: Bool) -> FileItem {
        FileItem(
            url: URL(filePath: "/nowhere/\(name)"), name: name, isDirectory: false, isPackage: false,
            isHidden: hidden, isSymlink: false, isBrokenSymlink: false, size: 1, dateModified: nil,
            dateCreated: nil, kind: "Document"
        )
    }

    @Test func hiddenItemsAreDimmedAndAReusedCellIsNot() {
        let identifier = NSUserInterfaceItemIdentifier("name")
        let name = NameCellView(identifier: identifier)
        let icons = IconCache()

        name.configure(item(".hidden", hidden: true), icons: icons)
        #expect(name.imageView?.alphaValue == 0.5)
        #expect(name.textField?.textColor == .secondaryLabelColor)

        name.configure(item("plain", hidden: false), icons: icons)
        #expect(name.imageView?.alphaValue == 1)
        #expect(name.textField?.textColor == .labelColor)

        let other = TextCellView(identifier: identifier)
        other.configure("1 byte", dimmed: true)
        #expect(other.textField?.textColor == .tertiaryLabelColor)
        other.configure("1 byte", dimmed: false)
        #expect(other.textField?.textColor == .secondaryLabelColor)
    }
}
