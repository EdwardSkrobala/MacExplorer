import AppKit
import ExplorerCore

/// Renaming several items at once: the mode and its fields, over a live preview.
@MainActor final class BatchRenameSheet: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    /// The names already in the folder, and how its volume compares them.
    private struct Folder: Sendable {
        var names: Set<String>
        var caseInsensitive: Bool
    }

    /// `items` are renamed in the order given. `apply` gets those whose name changes.
    static func present(items: [FileItem], in window: NSWindow, apply: @escaping ([(URL, String)]) -> Void) {
        guard window.attachedSheet == nil, let first = items.first else { return }
        Task {
            let folder = await read(first.url.deletingLastPathComponent())
            guard window.attachedSheet == nil else { return }
            let sheet = BatchRenameSheet(items: items, folder: folder)
            // The handler keeps the controller alive while the sheet is up.
            window.beginSheet(sheet.panel) { response in
                if response == .OK { apply(sheet.changes) }
            }
        }
    }

    @concurrent private static func read(_ folder: URL) async -> Folder {
        let path = folder.path(percentEncoded: false)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        let values = try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        return Folder(names: Set(names), caseInsensitive: values?.volumeSupportsCaseSensitiveNames != true)
    }

    private let items: [FileItem]
    private let folder: Folder
    private var previews: [RenamePreview] = []
    private let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 440), styleMask: [.titled], backing: .buffered,
        defer: true
    )

    private let mode = NSPopUpButton()
    private let text = BatchRenameSheet.field("batchRenameText", placeholder: "Name")
    private let numbered = NSButton(checkboxWithTitle: "Number", target: nil, action: nil)
    private let start = BatchRenameSheet.field("batchRenameStart", placeholder: "Start", width: 56)
    private let digits = BatchRenameSheet.field("batchRenameDigits", placeholder: "Digits", width: 40)
    private let numberPosition = NSPopUpButton()
    private let date = NSPopUpButton()
    private let find = BatchRenameSheet.field("batchRenameFind", placeholder: "Find")
    private let replacement = BatchRenameSheet.field("batchRenameReplacement", placeholder: "Replace with")
    private let matchCase = NSButton(checkboxWithTitle: "Match case", target: nil, action: nil)
    private let added = BatchRenameSheet.field("batchRenameAdded", placeholder: "Text to add")
    private let addPosition = NSPopUpButton()
    private var groups: [NSStackView] = []
    private let table = NSTableView()
    private let apply = NSButton(title: "Rename", target: nil, action: nil)

    private static let dateSources: [DateStamp.Source?] = [nil, .modified, .created, .today]

    private var changes: [(URL, String)] {
        previews.filter { $0.problem == nil }.map { ($0.item.url, $0.newName) }
    }

    private init(items: [FileItem], folder: Folder) {
        self.items = items
        self.folder = folder
        super.init()
        build()
        update()
    }

    // MARK: - Layout

    private static func field(_ identifier: String, placeholder: String, width: CGFloat = 200) -> NSTextField {
        let field = NSTextField(string: "")
        field.placeholderString = placeholder
        field.setAccessibilityIdentifier(identifier)
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    private func build() {
        let heading = NSTextField(labelWithString: "Rename \(items.count.formatted()) items")
        heading.font = .boldSystemFont(ofSize: 13)

        mode.addItems(withTitles: ["Format", "Replace Text", "Add Text"])
        mode.setAccessibilityIdentifier("batchRenameMode")
        numberPosition.addItems(withTitles: ["After name", "Before name"])
        date.addItems(withTitles: ["No date", "Date modified", "Date created", "Today"])
        addPosition.addItems(withTitles: ["After name", "Before name"])
        numbered.state = .on
        numbered.setAccessibilityIdentifier("batchRenameNumbered")
        start.stringValue = "1"
        digits.stringValue = "3"

        for control in [mode, numberPosition, date, addPosition, numbered, matchCase] as [NSControl] {
            control.target = self
            control.action = #selector(update)
        }
        for field in [text, start, digits, find, replacement, added] { field.delegate = self }

        let format = NSStackView(views: [
            NSStackView(views: [text, date]),
            NSStackView(views: [numbered, NSTextField(labelWithString: "from"), start,
                                NSTextField(labelWithString: "digits"), digits, numberPosition]),
        ])
        format.orientation = .vertical
        format.alignment = .leading
        groups = [format, NSStackView(views: [find, replacement, matchCase]), NSStackView(views: [added, addPosition])]

        for (identifier, title) in [("old", "Old name"), ("new", "New name")] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = identifier == "old" ? 220 : 370
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false
        table.setAccessibilityIdentifier("batchRenamePreview")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        cancel.setAccessibilityIdentifier("batchRenameCancel")
        apply.target = self
        apply.action = #selector(rename)
        apply.keyEquivalent = "\r"
        apply.setAccessibilityIdentifier("batchRenameApply")
        let buttons = NSStackView()
        buttons.addView(cancel, in: .trailing)
        buttons.addView(apply, in: .trailing)

        let content = NSStackView(views: [heading, mode] + groups + [scroll, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for view in [scroll, buttons] as [NSView] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -32).isActive = true
        }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        content.widthAnchor.constraint(equalToConstant: 640).isActive = true
        content.heightAnchor.constraint(equalToConstant: 440).isActive = true
        panel.contentView = content
        panel.initialFirstResponder = text
    }

    // MARK: - Preview

    private var renameMode: RenameMode {
        switch mode.indexOfSelectedItem {
        case 1:
            return .replace(
                find: find.stringValue, with: replacement.stringValue, caseSensitive: matchCase.state == .on
            )
        case 2:
            return .add(text: added.stringValue, position: addPosition.indexOfSelectedItem == 1 ? .before : .after)
        default:
            func number(_ field: NSTextField, _ range: ClosedRange<Int>, _ fallback: Int) -> Int {
                min(max(Int(field.stringValue) ?? fallback, range.lowerBound), range.upperBound)
            }
            let counter = numbered.state == .on ? Counter(
                start: number(start, 0...999_999_999, 1), digits: number(digits, 1...10, 1),
                position: numberPosition.indexOfSelectedItem == 1 ? .before : .after
            ) : nil
            let source = Self.dateSources[max(date.indexOfSelectedItem, 0)]
            return .format(text: text.stringValue, counter: counter, date: source.map { DateStamp(source: $0) })
        }
    }

    @objc private func update() {
        for (index, group) in groups.enumerated() { group.isHidden = index != mode.indexOfSelectedItem }
        previews = RenamePlan.preview(
            items: items, mode: renameMode, existingNames: folder.names, caseInsensitive: folder.caseInsensitive
        )
        apply.isEnabled = !Self.isMissingText(renameMode) && Self.canApply(previews)
        table.reloadData()
    }

    /// The text the mode is about has not been typed.
    static func isMissingText(_ mode: RenameMode) -> Bool {
        switch mode {
        case .format(let text, _, _): text.isEmpty
        case .replace(let find, _, _): find.isEmpty
        case .add(let text, _): text.isEmpty
        }
    }

    /// An item keeping its name stands in no one's way; anything else wrong does.
    static func canApply(_ previews: [RenamePreview]) -> Bool {
        previews.contains { $0.problem == nil } && previews.allSatisfy { $0.problem == nil || $0.problem == .unchanged }
    }

    /// What the preview says beside a new name, and in which colour.
    static func note(_ preview: RenamePreview) -> (String, NSColor)? {
        if let problem = preview.problem {
            return switch problem {
            case .empty: ("The name is empty", .systemRed)
            case .invalidCharacter(let character):
                ("Can't contain \u{201C}\(character == "\0" ? " " : character)\u{201D}", .systemRed)
            case .tooLong: ("The name is too long", .systemRed)
            case .duplicateInBatch: ("Same name as another item", .systemRed)
            case .existsInFolder: ("Already exists in this folder", .systemRed)
            case .unchanged: ("Unchanged", .secondaryLabelColor)
            }
        }
        let warnings = preview.warnings.map {
            switch $0 {
            case .startsWithDot: "Will be hidden"
            case .trailingSpaceOrDot: "Ends with a space or period"
            }
        }
        return warnings.isEmpty ? nil : (warnings.joined(separator: ", "), .systemOrange)
    }

    func controlTextDidChange(_ notification: Notification) {
        update()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { previews.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let preview = previews[row]
        let label: NSTextField
        if column?.identifier.rawValue == "old" {
            label = NSTextField(labelWithString: preview.item.url.lastPathComponent)
        } else if let (note, color) = Self.note(preview) {
            label = NSTextField(labelWithString: "\(preview.newName) \u{2014} \(note)")
            label.textColor = color
        } else {
            label = NSTextField(labelWithString: preview.newName)
        }
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = label.stringValue
        return label
    }

    // MARK: - Ending

    @objc private func rename() {
        panel.sheetParent?.endSheet(panel, returnCode: .OK)
    }

    @objc private func cancel() {
        panel.sheetParent?.endSheet(panel, returnCode: .cancel)
    }
}
