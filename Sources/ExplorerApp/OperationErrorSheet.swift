import AppKit
import ExplorerCore

/// Asks what to do about an item that failed.
@MainActor enum OperationErrorSheet {
    /// Cancels without asking only once the operation is cancelled.
    static func ask(
        _ error: OperationError, isBatch: Bool, for run: OperationRun
    ) async -> (ErrorChoice, applyToAll: Bool) {
        guard !run.isCancelled else { return (.cancel, false) }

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
            alert.suppressionButton?.title = "Apply to all (Skip only)"
            alert.suppressionButton?.setAccessibilityIdentifier("errorApplyToAll")
        }

        let response = await OperationAlert.show(alert, for: run)
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard choices.indices.contains(index) else { return (.cancel, false) }
        return (choices[index].1, alert.suppressionButton?.state == .on)
    }
}
