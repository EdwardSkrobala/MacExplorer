import AppKit

/// Asks which way round, or into where, to merge.
@MainActor final class MergeSheet: NSObject {
    private var source: URL
    private var target: URL
    private let alert = NSAlert()

    private init(source: URL, target: URL) {
        self.source = source
        self.target = target
    }

    static func title(_ source: URL, _ target: URL) -> String {
        "Merge \u{201C}\(source.lastPathComponent)\u{201D} into \u{201C}\(target.lastPathComponent)\u{201D}"
    }

    /// Two folders: one goes into the other, and the user may swap them.
    static func present(_ first: URL, _ second: URL, in window: NSWindow, merge: @escaping (URL, URL) -> Void) {
        guard window.attachedSheet == nil else { return }
        let sheet = MergeSheet(source: first, target: second)
        let alert = sheet.alert
        alert.messageText = title(first, second)
        alert.informativeText = "What the first folder holds moves into the second, and the emptied folder goes to the Trash."
        alert.addButton(withTitle: "Merge").setAccessibilityIdentifier("mergeConfirm")
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.setAccessibilityIdentifier("mergeCancel")
        cancel.keyEquivalent = "\u{1b}"
        let swap = NSButton(title: "Swap", target: sheet, action: #selector(swapFolders))
        swap.setAccessibilityIdentifier("mergeSwap")
        alert.accessoryView = swap
        // The handler keeps the controller, the button's target, alive while the sheet is up.
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { merge(sheet.source, sheet.target) }
        }
    }

    /// One folder: the user picks what it goes into.
    static func chooseTarget(for source: URL, in window: NSWindow, merge: @escaping (URL, URL) -> Void) {
        guard window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = source.deletingLastPathComponent()
        panel.message = "Merge \u{201C}\(source.lastPathComponent)\u{201D} into:"
        panel.prompt = "Merge"
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let target = panel.url { merge(source, target) }
        }
    }

    @objc private func swapFolders() {
        (source, target) = (target, source)
        alert.messageText = Self.title(source, target)
        alert.layout()
    }
}
