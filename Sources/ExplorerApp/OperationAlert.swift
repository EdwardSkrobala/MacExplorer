import AppKit

/// Puts an operation's question in front of the user. It is never answered for them: a hidden or
/// minimized window is brought back, and with no window the question is asked on its own.
@MainActor enum OperationAlert {
    enum Presentation {
        case sheet, appModal
    }

    /// A window that is out of sight because it, or the app, was put away can still take a sheet;
    /// one that is out of sight otherwise has been closed.
    static func presentation(
        hasWindow: Bool, isVisible: Bool, isMiniaturized: Bool, isAppHidden: Bool
    ) -> Presentation {
        hasWindow && (isVisible || isMiniaturized || isAppHidden) ? .sheet : .appModal
    }

    static func show(_ alert: NSAlert, for run: OperationRun) async -> NSApplication.ModalResponse {
        let window = run.window
        let presentation = presentation(
            hasWindow: window != nil && (window as? BrowserWindow)?.isClosed != true, isVisible: window?.isVisible == true,
            isMiniaturized: window?.isMiniaturized == true, isAppHidden: NSApp.isHidden
        )
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        // Does nothing while the app is in front.
        NSApp.requestUserAttention(.criticalRequest)
        run.sheet = alert.window
        defer { run.sheet = nil }
        if presentation == .sheet, let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            return await alert.beginSheetModal(for: window)
        }
        NSApp.activate()
        return await withCheckedContinuation { continuation in
            // From the run loop, so that the main actor's other work goes on under the alert. In the
            // modal panel mode too: AppKit stays in it while a quit is waiting for its answer.
            RunLoop.main.perform(inModes: [.default, .modalPanel]) {
                MainActor.assumeIsolated {
                    // Cancelled before it could be shown, when there is nothing to end yet.
                    continuation.resume(returning: run.isCancelled ? .abort : alert.runModal())
                }
            }
        }
    }
}
