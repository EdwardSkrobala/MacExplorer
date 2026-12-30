import AppKit
import ExplorerCore

/// Asks what to do about an item that would land on an existing one.
@MainActor enum ConflictSheet {
    /// What the sheet shows of one of the two items.
    private struct Details: Sendable {
        var size: Int64?
        var modified: Date?
    }

    /// Skips if there is no window to ask in, or the operation is cancelled.
    static func ask(_ request: ConflictRequest, for run: OperationRun) async -> (ConflictChoice, applyToAll: Bool) {
        let existing = await details(of: request.existing)
        let source = await details(of: request.source)
        let icons = IconCache()
        let existingIcon = await icons.icon(for: .path(request.existing.path(percentEncoded: false)))
        let sourceIcon = await icons.icon(for: .path(request.source.path(percentEncoded: false)))
        guard !run.isCancelled, let window = run.window, window.isVisible || window.isMiniaturized else {
            return (.skip, false)
        }
        window.deminiaturize(nil)

        let alert = NSAlert()
        let name = request.existing.lastPathComponent
        let folder = request.existing.deletingLastPathComponent().lastPathComponent
        alert.messageText = "An item named \u{201C}\(name)\u{201D} already exists in \u{201C}\(folder)\u{201D}."
        let stack = NSStackView(views: [
            row("Existing item", existingIcon, request.existing, existing),
            row("New item", sourceIcon, request.source, source),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        alert.accessoryView = stack

        for (title, identifier) in [
            ("Replace", "conflictReplace"), ("Skip", "conflictSkip"), ("Keep Both", "conflictKeepBoth"),
        ] {
            alert.addButton(withTitle: title).setAccessibilityIdentifier(identifier)
        }
        // Return must not replace.
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = applyToAllTitle(remaining: request.remaining)
        alert.suppressionButton?.setAccessibilityIdentifier("conflictApplyToAll")

        run.sheet = alert.window
        let response = await alert.beginSheetModal(for: window)
        run.sheet = nil
        let all = alert.suppressionButton?.state == .on
        switch response {
        case .alertFirstButtonReturn: return (.replace, all)
        case .alertSecondButtonReturn: return (.skip, all)
        case .alertThirdButtonReturn: return (.keepBoth, all)
        default: return (.skip, false)
        }
    }

    /// The count is left out where the engine does not know it, as in a merge within a volume.
    static func applyToAllTitle(remaining: Int) -> String {
        let title = "Do this for all remaining conflicts"
        return remaining > 0 ? "\(title) (\(remaining.formatted()))" : title
    }

    private static func row(_ heading: String, _ icon: NSImage, _ url: URL, _ details: Details) -> NSView {
        let image = NSImageView(image: icon)
        image.widthAnchor.constraint(equalToConstant: 32).isActive = true
        image.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let title = NSTextField(labelWithString: "\(heading): \(url.lastPathComponent)")
        title.lineBreakMode = .byTruncatingMiddle
        title.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let facts = [details.size.map { Formatters.size(bytes: $0) }, details.modified.map { Formatters.date($0) }]
        let info = NSTextField(labelWithString: facts.compactMap { $0 }.joined(separator: " \u{2014} "))
        info.font = .systemFont(ofSize: 11)
        info.textColor = .secondaryLabelColor
        let text = NSStackView(views: [title, info])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        return NSStackView(views: [image, text])
    }

    @concurrent private static func details(of url: URL) async -> Details {
        var url = url
        url.removeAllCachedResourceValues()
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
        return Details(
            size: values?.isDirectory == true ? nil : values?.fileSize.map(Int64.init),
            modified: values?.contentModificationDate
        )
    }
}
