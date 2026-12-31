import AppKit
import ExplorerCore

/// File ▸ New: what the templates folder holds. The folder is read off the main thread, at the
/// start and each time the menu opens, and the menu filled when it has been.
@MainActor final class TemplatesMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "New")
    private let directory: URL
    private var shown: [Template]?
    private var loading: Task<Void, Never>?

    init(directory: URL) {
        self.directory = directory
        super.init()
        menu.delegate = self
        show([])
    }

    func load() {
        guard loading == nil else { return }
        loading = Task {
            let templates = await Self.read(directory)
            if templates != shown { show(templates) }
            loading = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        load()
    }

    /// No template has a key, so looking one up must not read the folder.
    func menuHasKeyEquivalent(
        _ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
        action: UnsafeMutablePointer<Selector?>
    ) -> Bool {
        false
    }

    /// The name a new file gets, if not the template's own.
    static func newName(for template: URL) -> String? {
        template.lastPathComponent == "Text Document.txt" ? "New Text Document.txt" : nil
    }

    /// Seeds the folder on first use, then lists it. Nothing is offered if it cannot be read.
    @concurrent static func read(_ directory: URL) async -> [Template] {
        try? Templates.seed(directory)
        return (try? Templates.list(in: directory)) ?? []
    }

    /// A menu like File ▸ New with a Folder item on top, for a context menu.
    func contextMenu() -> NSMenu {
        load()
        let copy = NSMenu(title: "New")
        copy.addItem(
            withTitle: "Folder", action: #selector(BrowserWindowController.menuNewFolder(_:)), keyEquivalent: ""
        )
        fill(copy, with: shown ?? [])
        return copy
    }

    private func show(_ templates: [Template]) {
        shown = templates
        menu.removeAllItems()
        fill(menu, with: templates)
    }

    private func fill(_ menu: NSMenu, with templates: [Template]) {
        // Offered even when its template has been removed.
        if !templates.contains(where: { $0.url.lastPathComponent == "Text Document.txt" }) {
            menu.addItem(
                withTitle: "Text Document",
                action: #selector(BrowserWindowController.menuNewTextDocument(_:)), keyEquivalent: ""
            )
        }
        for template in templates {
            let item = menu.addItem(
                withTitle: template.name, action: #selector(BrowserWindowController.menuNewFromTemplate(_:)),
                keyEquivalent: ""
            )
            item.representedObject = template.url
        }
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Open Templates Folder",
            action: #selector(BrowserWindowController.menuOpenTemplates(_:)), keyEquivalent: ""
        ).representedObject = directory
    }
}
