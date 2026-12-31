import AppKit

/// The text field laid over a name in the table while it is renamed. It is no part of any row, so
/// the rows can be reloaded under it without ending the edit. It sits beside the table, in the clip
/// view, so that it scrolls along and accessibility, which sees only rows in a table, finds it.
@MainActor final class RenameEditor: NSObject, NSTextFieldDelegate {
    let field = NSTextField()
    /// The item being renamed; nil when not editing.
    private(set) var url: URL?
    /// The edit ended with a name to apply, changed or not.
    var onCommit: ((URL, String) -> Void)?

    override init() {
        super.init()
        field.font = .systemFont(ofSize: 0)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityIdentifier("renameField")
    }

    private weak var table: NSTableView?

    func begin(_ url: URL, text: String, selecting length: Int, in table: NSTableView, frame: NSRect) {
        self.url = url
        self.table = table
        field.stringValue = text
        table.superview?.addSubview(field, positioned: .above, relativeTo: table)
        move(to: frame)
        field.window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: length)
    }

    /// Over the name in the table's cell at `cell`, clear of its icon.
    func move(to cell: NSRect) {
        guard let table, let container = field.superview else { return }
        let frame = container.convert(cell, from: table)
        field.frame = NSRect(x: frame.minX + 22, y: frame.midY - 11, width: max(40, frame.width - 22), height: 22)
    }

    /// Ends the edit, if there is one. Focus goes back to the table if the field had it.
    func finish(commit: Bool) {
        guard let url else { return }
        self.url = nil
        let typed = field.stringValue
        if let editor = field.currentEditor(), field.window?.firstResponder === editor {
            field.window?.makeFirstResponder(table)
        }
        field.removeFromSuperview()
        if commit { onCommit?(url, typed) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            finish(commit: true)
        case #selector(NSResponder.cancelOperation(_:)):
            finish(commit: false)
        default:
            return false
        }
        return true
    }

    /// Focus went elsewhere, as with a click on another row.
    func controlTextDidEndEditing(_ notification: Notification) {
        finish(commit: true)
    }
}
