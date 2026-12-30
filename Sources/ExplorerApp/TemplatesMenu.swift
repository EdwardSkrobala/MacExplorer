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

    /// The name a new file gets, if not the template's own.
    static func newName(for template: URL) -> String? {
        template.lastPathComponent == "Text Document.txt" ? "New Text Document.txt" : nil
    }

    /// Seeds the folder on first use, then lists it. Nothing is offered if it cannot be read.
    @concurrent static func read(_ directory: URL) async -> [Template] {
        try? Templates.seed(directory)
        return (try? Templates.list(in: directory)) ?? []
    }

    private func show(_ templates: [Template]) {
        shown = templates
        menu.removeAllItems()
        for template in templates {
            let item = menu.addItem(
                withTitle: template.name, action: #selector(BrowserWindowController.menuNewFromTemplate(_:)),
                keyEquivalent: ""
            )
            item.representedObject = template.url
        }
        if !templates.isEmpty { menu.addItem(.separator()) }
        menu.addItem(
            withTitle: "Open Templates Folder",
            action: #selector(BrowserWindowController.menuOpenTemplates(_:)), keyEquivalent: ""
        ).representedObject = directory
    }
}
