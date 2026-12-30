import AppKit
import ExplorerCore

/// Asks what to do about an item that failed.
@MainActor enum OperationErrorSheet {
    /// Cancels if there is no window to ask in, or the operation is cancelled already.
    static func ask(
        _ error: OperationError, isBatch: Bool, for run: OperationRun
    ) async -> (ErrorChoice, applyToAll: Bool) {
        guard !run.isCancelled, let window = run.window, window.isVisible || window.isMiniaturized else {
            return (.cancel, false)
        }
        window.deminiaturize(nil)

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\u{201C}\(error.url.lastPathComponent)\u{201D} couldn't be processed."
        alert.informativeText = error.message
        // A batch rename is all or none, so there is nothing to skip to.
        let choices: [(String, ErrorChoice)] = isBatch
            ? [("Cancel", .cancel), ("Retry", .retry)]
            : [("Skip", .skip), ("Retry", .retry), ("Cancel", .cancel)]
        for (title, _) in choices {
            alert.addButton(withTitle: title).setAccessibilityIdentifier("error\(title)")
        }
        if !isBatch {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Apply to all"
            alert.suppressionButton?.setAccessibilityIdentifier("errorApplyToAll")
        }

        run.sheet = alert.window
        let response = await alert.beginSheetModal(for: window)
        run.sheet = nil
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard choices.indices.contains(index) else { return (.cancel, false) }
        return (choices[index].1, alert.suppressionButton?.state == .on)
    }
}
