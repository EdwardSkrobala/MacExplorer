import AppKit
import ExplorerCore

/// Renaming several items at once. A stand-in until the sheet is built.
@MainActor enum BatchRenameSheet {
    static func present(items: [FileItem], in window: NSWindow) {
        guard window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Batch rename arrives in the next update."
        alert.beginSheetModal(for: window)
    }
}
