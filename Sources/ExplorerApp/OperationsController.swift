import AppKit
import ExplorerCore

/// The window a file command acts in.
@MainActor struct OperationsTarget {
    let window: NSWindow
    let table: FileTableViewController
    let state: BrowserState

    @MainActor var isClosed: Bool { (window as? BrowserWindow)?.isClosed == true }
}

/// Runs the file commands: one per app, with the queue and the undo journal. Shows what needs
/// asking, and selects what an operation made.
@MainActor final class OperationsController {
    private let queue: FileOperationQueue
    private let panel = ProgressPanelController()
    private let journal = UndoJournal()
    /// One for the app, like the pasteboard it looks after.
    let clipboard: PasteboardController
    /// What the Edit menu names; nil while there is nothing to do or an operation is running.
    private(set) var undoTitle: String?
    private(set) var redoTitle: String?
    private var runs: [OperationRun] = []
    var runningCount: Int { runs.count }
    private let playsSounds: Bool
    /// Told whether any operation is running.
    var onRunningChange: ((Bool) -> Void)?

    private func busyChanged(_ isBusy: Bool) {
        onRunningChange?(isBusy)
    }

    init(
        playsSounds: Bool, queue: FileOperationQueue = FileOperationQueue(),
        clipboard: PasteboardController = PasteboardController()
    ) {
        self.clipboard = clipboard
        self.playsSounds = playsSounds
        self.queue = queue
    }

    // MARK: - Commands

    func moveToTrash(_ target: OperationsTarget) {
        let urls = target.table.selectedItems.map(\.url)
        guard target.table.isListingCurrent, !urls.isEmpty, mayRemoveSelection(target) else { return }
        // At once, away from what is going. The neighbour is not the user's choice, so another
        // press does nothing until they make one.
        target.table.selectNeighbourOfSelection()
        let ticket = target.table.selectionTicket
        Task {
            let result = await perform(.trash(urls), in: target)
            if playsSounds, result.undo != nil { NSSound(named: "dragToTrash")?.play() }
            // What would not go is selected again.
            target.table.selectWhenListed(result.errors.map(\.url), ticket: ticket)
        }
    }

    func deletePermanently(_ target: OperationsTarget) {
        let urls = target.table.selectedItems.map(\.url)
        guard target.table.isListingCurrent, !urls.isEmpty, target.window.attachedSheet == nil,
              mayRemoveSelection(target) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let items = urls.count == 1 ? "1 item" : "\(urls.count.formatted()) items"
        alert.messageText = "Permanently delete \(items)?"
        alert.informativeText = "You can't undo this action."
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        delete.setAccessibilityIdentifier("confirmDelete")
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.setAccessibilityIdentifier("cancelDelete")
        cancel.keyEquivalent = "\u{1b}"
        // Return as well as Escape must be the safe answer, and a button has only one key.
        let returnCancels = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak alert, weak cancel] event in
            guard event.window === alert?.window, [36, 76].contains(event.keyCode) else { return event }
            cancel?.performClick(nil)
            return nil
        }
        // With keyboard navigation, Space presses what has the focus. Laid out first, or the
        // alert chooses for itself.
        alert.layout()
        alert.window.initialFirstResponder = cancel
        alert.beginSheetModal(for: target.window) { [self] response in
            if let returnCancels { NSEvent.removeMonitor(returnCancels) }
            guard response == .alertFirstButtonReturn else { return }
            target.table.selectNeighbourOfSelection()
            Task { _ = await perform(.deletePermanently(urls), in: target) }
        }
    }

    /// Only what the user selected is removed: not the row the app chose on arriving somewhere,
    /// which a press of ⌫ meant as "back" would otherwise take.
    private func mayRemoveSelection(_ target: OperationsTarget) -> Bool {
        if target.table.isSelectionUsers { return true }
        if playsSounds { NSSound.beep() }
        return false
    }

    func duplicate(_ target: OperationsTarget) {
        let urls = target.table.selectedItems.map(\.url)
        guard target.table.isListingCurrent, !urls.isEmpty else { return }
        let ticket = target.table.selectionTicket
        Task {
            let result = await perform(.duplicate(urls), in: target)
            target.table.selectWhenListed(result.created, ticket: ticket)
        }
    }

    /// Gives the tag to those without it, or takes it from all if all have it.
    func toggleTag(_ tag: FileTag, on urls: [URL], _ target: OperationsTarget) {
        Task {
            let changes = await TagStore.changes(toggling: tag, on: urls)
            if !changes.isEmpty { _ = await perform(.setTags(changes), in: target) }
        }
    }

    // MARK: - Clipboard

    func copy(_ target: OperationsTarget) {
        let urls = target.table.selectedItems.map(\.url)
        guard target.table.isListingCurrent, !urls.isEmpty else { return }
        clipboard.copy(urls)
    }

    /// Cut items are moved by the next paste, so they have to be the user's own choice.
    func cut(_ target: OperationsTarget) {
        let urls = target.table.selectedItems.map(\.url)
        guard target.table.isListingCurrent, !urls.isEmpty, mayRemoveSelection(target) else { return }
        clipboard.cut(urls)
    }

    /// Pastes into `folder`, or else where `PasteboardController.destination` says. What was cut is
    /// moved, as is anything with `move`; the rest is copied.
    func paste(_ target: OperationsTarget, into folder: URL? = nil, move: Bool = false) {
        guard target.table.isListingCurrent else { return }
        // The files are read first: should another app write in between, they are not the cut ones.
        let urls = clipboard.fileURLs
        let isMove = move || (clipboard.isCutPending && clipboard.cutMatches(urls))
        guard !urls.isEmpty else { return }
        let current = target.state.history.current
        let destination = folder ?? PasteboardController.destination(
            selected: target.table.selectedItems, isUsers: target.table.isSelectionUsers,
            current: current, sources: urls, isMove: isMove
        )
        if isMove {
            // Cut and pasted where it was: nothing moves, and nothing is cut any more.
            let home = destination.lexicalPath
            if urls.allSatisfy({ $0.deletingLastPathComponent().lexicalPath == home }) { return clipboard.endCut() }
            // At once, so that a second paste does not chase files that are on their way.
            clipboard.clear()
        }
        let ticket = target.table.selectionTicket
        Task {
            let result = await perform(isMove ? .move(urls, to: destination) : .copy(urls, to: destination), in: target)
            if destination.lexicalPath == target.state.history.current.lexicalPath {
                target.table.selectWhenListed(result.created, ticket: ticket)
            }
        }
    }

    func drop(_ plan: FileDrop.Plan, _ target: OperationsTarget) {
        let ticket = target.table.selectionTicket
        Task {
            let result = await perform(
                plan.operation == .move ? .move(plan.sources, to: plan.folder) : .copy(plan.sources, to: plan.folder),
                in: target
            )
            if plan.folder.lexicalPath == target.state.history.current.lexicalPath {
                target.table.selectWhenListed(result.created, ticket: ticket)
            }
        }
    }

    /// Copy or Move to Other Pane. A move takes something away, so the selection has to be the
    /// user's own.
    func transfer(_ target: OperationsTarget, to folder: URL, move: Bool) {
        let urls = target.table.selectedItems.map(\.url)
        guard target.table.isListingCurrent, !urls.isEmpty, !move || mayRemoveSelection(target) else { return }
        // Both panes on one folder: there is nowhere to go.
        guard folder.lexicalPath != target.state.history.current.lexicalPath,
              !DropPolicy.isInside(folder, urls) else {
            if playsSounds { NSSound.beep() }
            return
        }
        if move { target.table.selectNeighbourOfSelection() }
        let ticket = target.table.selectionTicket
        Task {
            let result = await perform(move ? .move(urls, to: folder) : .copy(urls, to: folder), in: target)
            if move { target.table.selectWhenListed(result.errors.map(\.url), ticket: ticket) }
        }
    }

    func newFolder(_ target: OperationsTarget) {
        create(.createFolder(in: target.state.history.current, name: nil), in: target)
    }

    func newTextDocument(_ target: OperationsTarget) {
        create(.createFile(in: target.state.history.current, name: nil, template: nil), in: target)
    }

    private func create(_ operation: FileOperation, in target: OperationsTarget) {
        guard target.table.isListingCurrent else { return }
        let ticket = target.table.selectionTicket
        // The new row is renamed in the table, which therefore needs focus.
        target.table.focus()
        Task {
            let result = await perform(operation, in: target)
            target.table.selectWhenListed(result.created, ticket: ticket, rename: true)
        }
    }

    func newFile(from template: URL, _ target: OperationsTarget) {
        let name = TemplatesMenu.newName(for: template)
        create(.createFile(in: target.state.history.current, name: name, template: template), in: target)
    }

    func compress(_ target: OperationsTarget, format: ArchiveFormat) {
        let urls = target.table.selectedItems.map(\.url)
        guard target.table.isListingCurrent, !urls.isEmpty else { return }
        performSelectingResult(.compress(urls, format: format), in: target)
    }

    func extract(_ target: OperationsTarget) {
        guard target.table.isListingCurrent, let archive = target.table.selectedItems.first else { return }
        performSelectingResult(.extract(archive.url), in: target)
    }

    /// One selected folder goes into one the user picks; of two, one goes into the other.
    func mergeInto(_ target: OperationsTarget) {
        let urls = target.table.selectedItems.map(\.url)
        // The source is emptied and trashed, so it has to be the user's own choice.
        guard target.table.isListingCurrent, let first = urls.first, mayRemoveSelection(target) else { return }
        let apply: (URL, URL) -> Void = { [self] in merge($0, into: $1, target) }
        if urls.count == 2 {
            MergeSheet.present(first, urls[1], in: target.window, merge: apply)
        } else if urls.count == 1 {
            MergeSheet.chooseTarget(for: first, in: target.window, merge: apply)
        }
    }

    private func performSelectingResult(_ operation: FileOperation, in target: OperationsTarget) {
        let ticket = target.table.selectionTicket
        Task {
            let result = await perform(operation, in: target)
            target.table.selectWhenListed(result.created, ticket: ticket)
        }
    }

    /// Moves the contents of `source` into `destination`, asking about names both have.
    func merge(_ source: URL, into destination: URL, _ target: OperationsTarget) {
        Task { _ = await perform(.mergeInto(source: source, target: destination), in: target) }
    }

    /// One item is renamed in place, several together.
    func rename(_ target: OperationsTarget) {
        let items = target.table.selectedItems
        guard target.table.isListingCurrent, let first = items.first else { return }
        if items.count == 1 {
            target.table.beginRename(first.url)
        } else {
            let ticket = target.table.selectionTicket
            BatchRenameSheet.present(items: items, in: target.window) { [self] renames in
                Task {
                    let result = await perform(.batchRename(renames), in: target)
                    target.table.selectWhenListed(result.created, ticket: ticket)
                }
            }
        }
    }

    /// What is wrong with renaming `old` to `new`, as far as the names alone tell; nil if nothing.
    static func renameProblem(_ new: String, old: String) -> String? {
        if new.isEmpty { return "You must type a name." }
        if new == "." || new == ".." { return "\u{201C}\(new)\u{201D} is not a valid name." }
        // A ":" the name already has may stay.
        if new.contains("/") || new.contains("\0") || (new.contains(":") && !old.contains(":")) {
            return "A name can't contain \u{201C}:\u{201D} or \u{201C}/\u{201D}."
        }
        if new.utf8.count > 255 { return "That name is too long." }
        return nil
    }

    /// Applies a name typed in the table. One that can't be used is said so, and edited again.
    func applyRename(_ target: OperationsTarget, of url: URL, to typed: String) {
        let old = url.lastPathComponent
        guard !typed.utf8.elementsEqual(old.utf8), !target.isClosed else { return }
        if let problem = Self.renameProblem(typed, old: old) {
            refuse(typed, of: url, because: problem, in: target)
            return
        }
        let ticket = target.table.selectionTicket
        Task {
            // The first failure is reported below, so there is nothing to ask.
            let result = await perform(.rename(url, to: typed), in: target) { _ in (.cancel, false) }
            if let error = result.errors.first {
                refuse(typed, of: url, because: error.message, in: target)
            } else {
                target.table.selectWhenListed(result.created, ticket: ticket)
            }
        }
    }

    private func refuse(_ typed: String, of url: URL, because message: String, in target: OperationsTarget) {
        // A turn later: the edit may be ending because of a click still being handled.
        Task {
            let alert = NSAlert()
            alert.messageText = "The name \u{201C}\(typed)\u{201D} can't be used."
            alert.informativeText = message
            guard !target.isClosed else { return }
            await alert.beginSheetModal(for: target.window)
            target.table.focus()
            target.table.beginRename(url, typed: typed)
        }
    }

    // MARK: - Undo and redo

    func undo(_ target: OperationsTarget) {
        let ticket = target.table.selectionTicket
        let name = undoTitle.map { $0.replacingOccurrences(of: "Undo ", with: "Undoing ") }
        Task {
            let run = began(name ?? "Undoing\u{2026}", in: target)
            let result = await journal.undo(using: queue, started: follower(run))
            await ended(run)
            guard let result else { return }
            finish(result, in: target, ticket: ticket)
            if !result.errors.isEmpty { report(result.errors, title: "Not everything could be undone.", in: target) }
        }
    }

    func redo(_ target: OperationsTarget) {
        let ticket = target.table.selectionTicket
        let name = redoTitle.map { $0.replacingOccurrences(of: "Redo ", with: "Redoing ") }
        Task {
            let run = began(name ?? "Redoing\u{2026}", in: target)
            let result = await journal.redo(
                using: queue, conflicts: conflictResolver(run), errors: errorResolver(run),
                started: follower(run)
            )
            await ended(run)
            if let result { finish(result, in: target, ticket: ticket) }
        }
    }

    private func finish(_ result: OperationResult, in target: OperationsTarget, ticket: Int) {
        // A closed window has stopped watching, and must not start again.
        guard !target.isClosed else { return }
        target.state.reload()
        target.table.selectWhenListed(result.created, ticket: ticket)
    }

    // MARK: - Running

    /// Runs `operation` as a new action, then lists the folder again.
    private func perform(
        _ operation: FileOperation, in target: OperationsTarget, errors: ErrorResolver? = nil
    ) async -> OperationResult {
        let run = began(ProgressText.title(operation), in: target)
        let result = await journal.perform(
            operation, using: queue, conflicts: conflictResolver(run),
            errors: errors ?? errorResolver(run, isBatch: operation.isBatchRename), started: follower(run)
        )
        await ended(run)
        if !target.isClosed { target.state.reload() }
        return result
    }

    private func began(_ title: String, in target: OperationsTarget) -> OperationRun {
        undoTitle = nil
        redoTitle = nil
        busyChanged(true)
        let run = OperationRun(title: title, window: target.window)
        runs.append(run)
        // Only what takes a while is listed.
        run.reveal = Task { [panel] in
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil, !Task.isCancelled else { return }
            panel.add(run)
        }
        return run
    }

    private func follower(_ run: OperationRun) -> @Sendable (OperationHandle) -> Void {
        { [panel] handle in
            Task { @MainActor in
                run.attach(handle)
                for await progress in handle.progress {
                    run.progress = progress
                    panel.update(run)
                }
            }
        }
    }

    private func ended(_ run: OperationRun) async {
        run.reveal?.cancel()
        panel.remove(run)
        runs.removeAll { $0 === run }
        busyChanged(!runs.isEmpty)
        let undo = await journal.undoTitle
        let redo = await journal.redoTitle
        guard runs.isEmpty else { return }
        undoTitle = undo
        redoTitle = redo
    }

    /// Cancels everything and returns once it has all stopped, partial copies cleared away, or
    /// after `limit`: a volume that has stopped answering must not keep the app from quitting.
    func stopAll(within limit: Duration = .seconds(3)) async {
        for run in runs { run.cancel() }
        let deadline = ContinuousClock.now + limit
        while !runs.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: - Asking

    private func conflictResolver(_ run: OperationRun) -> ConflictResolver {
        { request in await ConflictSheet.ask(request, for: run) }
    }

    private func errorResolver(_ run: OperationRun, isBatch: Bool = false) -> ErrorResolver {
        { error in await OperationErrorSheet.ask(error, isBatch: isBatch, for: run) }
    }

    private func report(_ errors: [OperationError], title: String, in target: OperationsTarget) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = errors.prefix(5).map(\.message).joined(separator: "\n")
        let run = OperationRun(title: title, window: target.window)
        Task { _ = await OperationAlert.show(alert, for: run) }
    }
}

private extension FileOperation {
    var isBatchRename: Bool {
        if case .batchRename = self { true } else { false }
    }
}
