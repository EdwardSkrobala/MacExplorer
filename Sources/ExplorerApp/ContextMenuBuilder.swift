import AppKit
import ExplorerCore
import UniformTypeIdentifiers

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, enabled: Bool = true, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(chosen(_:)), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func chosen(_ sender: Any?) { run() }
}

/// The file table's context menus: one for the selected items, one for the folder's background.
@MainActor struct ContextMenuBuilder {
    var run: (Command) -> Void
    var openInTabs: (_ folders: [URL]) -> Void
    var openInWindows: (_ folders: [URL]) -> Void
    var isAvailable: (Command) -> Bool
    var compress: (ArchiveFormat) -> Void
    var canPaste: () -> Bool
    var paste: (_ folder: URL) -> Void
    var openTerminal: (_ folder: URL) -> Void
    var openWith: (_ files: [URL], _ application: URL) -> Void
    var chooseApplication: (_ files: [URL]) -> Void
    var addToFavorites: (_ folders: [URL]) -> Void
    var copyPaths: (_ urls: [URL], _ quoted: Bool) -> Void
    var newMenu: () -> NSMenu
    var sort: () -> FileSortDescriptor
    var setSort: (FileSortDescriptor) -> Void
    var showsHidden: () -> Bool
    var tagChoices: () -> [FileTag]
    var toggleTag: (_ tag: FileTag, _ urls: [URL]) -> Void

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        return menu
    }

    @discardableResult
    private func add(
        _ title: String, to menu: NSMenu, enabled: Bool = true, run: @escaping () -> Void
    ) -> NSMenuItem {
        let item = ActionMenuItem(title, enabled: enabled, run: run)
        menu.addItem(item)
        return item
    }

    private func command(_ title: String, _ command: Command, to menu: NSMenu, enabled: Bool = true) {
        add(title, to: menu, enabled: enabled && isAvailable(command)) { [run] in run(command) }
    }

    private func submenu(_ title: String, _ child: NSMenu, to menu: NSMenu) {
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
    }

    /// `current` is the folder shown.
    func itemMenu(for items: [FileItem], in current: URL) -> NSMenu {
        let menu = menu()
        let urls = items.map(\.url)
        let folder = items.count == 1 && items[0].isDirectory ? items[0].url : nil
        command("Open", .openSelection, to: menu)
        if items.allSatisfy(\.isDirectory) {
            add("Open in New Tab", to: menu) { [openInTabs] in openInTabs(urls) }
            add("Open in New Window", to: menu) { [openInWindows] in openInWindows(urls) }
        }
        if !items.contains(where: \.isDirectory) { submenu("Open With", openWithMenu(for: urls), to: menu) }
        add(folder == nil ? "Open Terminal Here" : "Open in Terminal", to: menu) { [openTerminal] in
            openTerminal(folder ?? current)
        }
        menu.addItem(.separator())
        command("Cut", .cut, to: menu)
        command("Copy", .copy, to: menu)
        if let folder { add("Paste", to: menu, enabled: canPaste()) { [paste] in paste(folder) } }
        menu.addItem(.separator())
        // Only a split tab has another pane.
        if isAvailable(.copyToOtherPane) {
            command("Copy to Other Pane", .copyToOtherPane, to: menu)
            command("Move to Other Pane", .moveToOtherPane, to: menu)
            menu.addItem(.separator())
        }
        command("Rename", .rename, to: menu)
        command("Duplicate", .duplicate, to: menu)
        if isAvailable(.compress) {
            let formats = self.menu()
            add("Zip", to: formats) { [self] in self.compress(.zip) }
            add("7z", to: formats) { [self] in self.compress(.sevenZip) }
            submenu("Compress", formats, to: menu)
        }
        if isAvailable(.extract) { command("Extract", .extract, to: menu) }
        if isAvailable(.mergeInto) { command("Merge Into\u{2026}", .mergeInto, to: menu) }
        if items.allSatisfy(\.isDirectory) {
            add("Add to Favorites", to: menu) { [addToFavorites] in addToFavorites(urls) }
        }
        add("Copy Path", to: menu) { [copyPaths] in copyPaths(urls, true) }
        let pathname = add("Copy as Pathname", to: menu) { [copyPaths] in copyPaths(urls, false) }
        pathname.keyEquivalentModifierMask = .option
        pathname.isAlternate = true
        menu.addItem(.separator())
        submenu("Tags", tagMenu(for: items), to: menu)
        let share = NSSharingServicePicker(items: urls).standardShareMenuItem
        share.title = "Share"
        menu.addItem(share)
        menu.addItem(.separator())
        command("Move to Trash", .moveToTrash, to: menu)
        command("Delete Permanently", .deletePermanently, to: menu)
        // AppKit appends Services itself, asking the table for the files.
        return menu
    }

    private func tagMenu(for items: [FileItem]) -> NSMenu {
        let menu = menu()
        for tag in tagChoices() {
            let item = add(tag.name, to: menu) { [toggleTag] in toggleTag(tag, items.map(\.url)) }
            let has = items.count { $0.tags.contains { $0.name == tag.name } }
            item.state = has == items.count ? .on : has > 0 ? .mixed : .off
            item.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [tag.color == .none ? .systemGray : tag.color.nsColor]))
        }
        return menu
    }

    func backgroundMenu(in current: URL) -> NSMenu {
        let menu = menu()
        submenu("New", newMenu(), to: menu)
        add("Paste", to: menu, enabled: canPaste()) { [paste] in paste(current) }
        add("Open Terminal Here", to: menu) { [openTerminal] in openTerminal(current) }
        menu.addItem(.separator())
        submenu("Sort By", sortMenu(), to: menu)
        add("Show Hidden Files", to: menu) { [run] in run(.toggleHiddenFiles) }.state = showsHidden() ? .on : .off
        add("Refresh", to: menu) { [run] in run(.refresh) }
        return menu
    }

    private func sortMenu() -> NSMenu {
        let menu = menu()
        let current = sort()
        let keys: [(String, SortKey)] = [
            ("Name", .name), ("Date Modified", .dateModified), ("Date Created", .dateCreated),
            ("Date Added", .dateAdded), ("Kind", .kind), ("Size", .size), ("Extension", .fileExtension),
        ]
        func choice(_ title: String, on: Bool, _ change: @escaping (inout FileSortDescriptor) -> Void) {
            add(title, to: menu) { [sort, setSort] in
                var wanted = sort()
                change(&wanted)
                setSort(wanted)
            }.state = on ? .on : .off
        }
        for (title, key) in keys { choice(title, on: current.key == key) { $0.key = key } }
        menu.addItem(.separator())
        choice("Ascending", on: current.ascending) { $0.ascending = true }
        choice("Descending", on: !current.ascending) { $0.ascending = false }
        menu.addItem(.separator())
        choice("Keep Folders on Top", on: current.foldersFirst) { $0.foldersFirst.toggle() }
        return menu
    }

    /// The applications for the first file's type, told by its name: nothing is read from disk.
    private func openWithMenu(for files: [URL]) -> NSMenu {
        let menu = menu()
        let type = files.first.flatMap { UTType(filenameExtension: $0.pathExtension) } ?? .data
        var seen: Set<String> = []
        for application in NSWorkspace.shared.urlsForApplications(toOpen: type) {
            let name = application.deletingPathExtension().lastPathComponent
            guard seen.insert(name).inserted else { continue }
            add(name, to: menu) { [openWith] in openWith(files, application) }
        }
        if !seen.isEmpty { menu.addItem(.separator()) }
        add("Other\u{2026}", to: menu) { [chooseApplication] in chooseApplication(files) }
        return menu
    }
}
