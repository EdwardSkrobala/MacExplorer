import AppKit
import ExplorerCore

/// Files on the pasteboard, as Finder reads and writes them, and which of them have been cut.
///
/// A cut is MacExplorer's own: the pasteboard holds what a copy would, so that Finder pastes a copy,
/// and the cut is remembered here for as long as the pasteboard is as we left it.
@MainActor final class PasteboardController {
    let pasteboard: NSPasteboard
    private var pendingCut: (changeCount: Int, paths: Set<String>)?
    private var watch: Task<Void, Never>?
    /// Told when what is cut changes.
    var onCutChange: (() -> Void)?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func copy(_ urls: [URL]) {
        write(urls)
        endCut()
    }

    func cut(_ urls: [URL]) {
        write(urls)
        pendingCut = (pasteboard.changeCount, Set(urls.map(\.path)))
        onCutChange?()
        // Nothing says when another app writes to the pasteboard, so it is looked at while a cut waits.
        watch?.cancel()
        watch = Task { [weak self] in
            while (try? await Task.sleep(for: .milliseconds(500))) != nil, !Task.isCancelled {
                guard let self, pendingCut != nil else { return }
                refresh()
            }
        }
    }

    /// True while what was cut is still what the pasteboard holds.
    var isCutPending: Bool {
        refresh()
        return pendingCut != nil
    }

    /// True if `urls` are the files that were cut.
    func cutMatches(_ urls: [URL]) -> Bool {
        pendingCut?.paths == Set(urls.map(\.path))
    }

    /// Whether to draw the item as cut. Looks only at what is already known.
    func isCut(_ url: URL) -> Bool {
        pendingCut?.paths.contains(url.path) == true
    }

    /// Forgets the cut if the pasteboard has been written to since.
    func refresh() {
        if let pendingCut, pendingCut.changeCount != pasteboard.changeCount { endCut() }
    }

    func endCut() {
        watch?.cancel()
        watch = nil
        guard pendingCut != nil else { return }
        pendingCut = nil
        onCutChange?()
    }

    /// Once cut files have been asked to move, their old names are of no use to anyone.
    func clear() {
        pasteboard.clearContents()
        endCut()
    }

    var hasFiles: Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    var fileURLs: [URL] {
        let found = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return found as? [URL] ?? []
    }

    /// One item per file. The pasteboard joins the items' names with newlines when read as text.
    private func write(_ urls: [URL]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map(Self.item))
    }

    /// What a copied or dragged file puts on a pasteboard.
    static func item(for url: URL) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(url.lastPathComponent, forType: .string)
        return item
    }

    /// Where Paste puts things: the one folder the user has selected, else the current one. A folder
    /// selected because it was just copied is not pasted into itself; its copy goes beside it.
    static func destination(
        selected: [FileItem], isUsers: Bool, current: URL, sources: [URL], isMove: Bool
    ) -> URL {
        guard isUsers, selected.count == 1, let folder = selected.first, folder.isDirectory else { return current }
        if !isMove, sources.contains(where: { $0.lexicalPath == folder.url.lexicalPath }) { return current }
        return folder.url
    }
}
