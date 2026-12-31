import AppKit
import ExplorerCore

/// The current folder as breadcrumbs or, in edit mode, as an editable path.
final class AddressBarView: NSView, NSTextFieldDelegate {
    var onNavigate: ((URL) -> Void)?
    /// A file's path was entered.
    var onRevealFile: ((URL) -> Void)?
    /// Files have been dropped on a breadcrumb.
    var onDrop: ((FileDrop.Plan) -> Void)?
    private let spring = SpringLoader()
    /// The drag that has sprung a segment open. The bar is laid out again after that, so what is
    /// under a resting pointer is no longer what was aimed at: for the rest of that drag the
    /// segments neither open nor take the drop.
    private var sprungDrag: Int?
    var onOpenTerminal: ((URL) -> Void)?
    var onCopyPath: ((URL) -> Void)?
    /// Edit mode ended and focus should go back to the folder's contents.
    var onFocusContent: (() -> Void)?
    /// Whether the subfolder menus include hidden folders.
    var showsHidden: () -> Bool = { false }

    private(set) var isEditing = false

    private var folder = URL.homeDirectory
    private var path = ""
    private var segments: [PathSegment] = []

    private let icon = NSImageView()
    private let field = NSTextField()
    private let overflow = BreadcrumbSegmentButton(
        symbol: "chevron.left.2", label: "Parent folders", identifier: "breadcrumbOverflow"
    )
    /// One pair per segment: its name, then the chevron listing its subfolders.
    private var crumbs: [(name: BreadcrumbSegmentButton, chevron: BreadcrumbSegmentButton)] = []
    /// Bumped by every submitted path and on leaving edit mode, so a late answer is dropped.
    private var attempt = 0
    /// Bumped by every menu asked for, so that only the latest one opens.
    private var menuRequest = 0

    private static let chevronWidth: CGFloat = 18
    private static let overflowWidth: CGFloat = 24
    /// Kept free after the last breadcrumb, to click into edit mode.
    private static let clickableTail: CGFloat = 40

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Address")
        setAccessibilityIdentifier("addressBar")

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.isHidden = true
        field.delegate = self
        field.setAccessibilityIdentifier("addressField")

        overflow.target = self
        overflow.action = #selector(showCollapsed)
        overflow.isHidden = true

        for view in [icon, overflow, field] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func accessibilityValue() -> Any? { path }

    /// Follows the current folder. In edit mode the typed text is left alone.
    func show(_ folder: URL) {
        self.folder = folder
        let path = folder.lexicalPath
        guard path != self.path else { return }
        self.path = path
        NSAccessibility.post(element: self, notification: .valueChanged)
        reread()
    }

    /// Reads the names of the breadcrumbs again, as after a volume is renamed.
    func reread() {
        let (folder, path) = (folder, path)
        Task {
            let segments = await Self.segments(of: folder)
            guard path == self.path, segments != self.segments else { return }
            rebuild(segments)
        }
    }

    // MARK: - Edit mode

    func beginEditing() {
        if isEditing, let editor = field.currentEditor() {
            editor.selectAll(nil)
            return
        }
        isEditing = true
        field.stringValue = path
        field.isHidden = false
        needsLayout = true
        needsDisplay = true
        // Selects the whole text. (`selectText` would end the editing just begun.)
        window?.makeFirstResponder(field)
    }

    private func leaveEditMode() {
        isEditing = false
        attempt += 1
        needsLayout = true
        needsDisplay = true
    }

    /// Back to breadcrumbs, with focus on the contents.
    private func finishEditing() {
        guard isEditing else { return }
        leaveEditMode()
        onFocusContent?()
        field.isHidden = true
    }

    private func submit() {
        let text = field.stringValue
        let base = folder
        attempt += 1
        let attempt = attempt
        Task {
            let resolution = await Self.resolve(text, relativeTo: base)
            // Not if the user has moved on in the meantime.
            guard attempt == self.attempt, isEditing, field.stringValue == text else { return }
            switch resolution {
            case .directory(let url):
                finishEditing()
                onNavigate?(url)
            case .file(let url):
                finishEditing()
                onRevealFile?(url)
            case .invalid:
                shake()
            }
        }
    }

    private func shake() {
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, -8, 8, -6, 6, -3, 3, 0]
        animation.duration = 0.35
        layer?.add(animation, forKey: "shake")
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)): submit()
        case #selector(cancelOperation(_:)): finishEditing()
        default: return false
        }
        return true
    }

    /// Focus was lost, by a click elsewhere or Tab.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard isEditing else { return }
        leaveEditMode()
        field.isHidden = true
        // Where focus is going is not settled yet. If it goes nowhere, the contents take it.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, window.firstResponder === window else { return }
            onFocusContent?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        beginEditing()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === icon ? self : hit
    }

    // MARK: - Breadcrumbs

    private func rebuild(_ segments: [PathSegment]) {
        // A timer armed for a button that is being removed must not fire.
        spring.cancel()
        self.segments = segments
        for crumb in crumbs {
            crumb.name.removeFromSuperview()
            crumb.chevron.removeFromSuperview()
        }
        crumbs = segments.enumerated().map { index, segment in
            let name = BreadcrumbSegmentButton(title: segment.title, identifier: "breadcrumbSegment-\(index)")
            name.action = #selector(openSegment)
            name.menu = segmentMenu(segment.url)
            takeDrops(name, into: segment.url)
            let chevron = BreadcrumbSegmentButton(
                symbol: "chevron.right", label: "Folders in \(segment.title)",
                identifier: "breadcrumbChevron-\(index)"
            )
            chevron.action = #selector(showSubfolders)
            for button in [name, chevron] {
                button.tag = index
                button.target = self
                addSubview(button)
            }
            return (name, chevron)
        }
        // A generic icon: the folder's own would have to be read from disk.
        icon.image = segments.count == 1
            ? NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Volume")
            : NSWorkspace.shared.icon(for: .folder)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let midY = bounds.midY
        icon.frame = NSRect(x: 8, y: midY - 8, width: 16, height: 16)
        var x = icon.frame.maxX + 6

        let fieldHeight = field.intrinsicContentSize.height
        field.frame = NSRect(x: x, y: midY - fieldHeight / 2, width: max(0, bounds.width - x - 8), height: fieldHeight)

        // Drop leading segments until the rest fit; the last one always stays.
        let widths = crumbs.map { ceil($0.name.intrinsicContentSize.width) + 10 }
        let available = bounds.width - x - Self.clickableTail
        var first = 0
        var needed = widths.reduce(0, +) + Self.chevronWidth * CGFloat(widths.count)
        while first < crumbs.count - 1, needed + (first > 0 ? Self.overflowWidth : 0) > available {
            needed -= widths[first] + Self.chevronWidth
            first += 1
        }

        overflow.isHidden = isEditing || first == 0
        overflow.frame = NSRect(x: x, y: midY - 11, width: Self.overflowWidth, height: 22)
        if first > 0 { x += Self.overflowWidth }

        for (index, crumb) in crumbs.enumerated() {
            let isShown = !isEditing && index >= first
            crumb.name.isHidden = !isShown
            crumb.chevron.isHidden = !isShown
            guard isShown else { continue }
            // Only a lone last segment can be too wide; it is truncated.
            let room = max(0, bounds.width - x - Self.chevronWidth - 8)
            crumb.name.frame = NSRect(x: x, y: midY - 11, width: min(widths[index], room), height: 22)
            x = crumb.name.frame.maxX
            crumb.chevron.frame = NSRect(x: x, y: midY - 11, width: Self.chevronWidth, height: 22)
            x = crumb.chevron.frame.maxX
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        NSColor.textBackgroundColor.setFill()
        outline.fill()
        (isEditing ? NSColor.controlAccentColor : .separatorColor).setStroke()
        outline.lineWidth = isEditing ? 2 : 1
        outline.stroke()
    }

    private func takeDrops(_ button: BreadcrumbSegmentButton, into folder: URL) {
        button.registerForDraggedTypes([.fileURL])
        button.dragOver = { [weak self] info in
            guard let self else { return [] }
            let drag = info.draggingSequenceNumber
            guard drag != sprungDrag else { return [] }
            spring.hover(folder, dragging: info) { [weak self] in
                self?.sprungDrag = drag
                self?.onNavigate?($0)
            }
            return FileDrop.plan(info, into: folder)?.drag ?? []
        }
        button.dragLeft = { [spring] in spring.cancel() }
        button.dropped = { [weak self] info in
            guard let self else { return false }
            spring.cancel()
            guard info.draggingSequenceNumber != sprungDrag,
                  let plan = FileDrop.plan(info, into: folder) else { return false }
            onDrop?(plan)
            return true
        }
    }

    private func segmentMenu(_ url: URL) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionMenuItem("Open Terminal Here") { [weak self] in self?.onOpenTerminal?(url) })
        menu.addItem(ActionMenuItem("Copy Path") { [weak self] in self?.onCopyPath?(url) })
        return menu
    }

    @objc private func openSegment(_ button: NSButton) {
        guard segments.indices.contains(button.tag) else { return }
        onNavigate?(segments[button.tag].url)
    }

    /// The segments that did not fit, nearest first.
    @objc private func showCollapsed() {
        menuRequest += 1
        let hidden = crumbs.indices.prefix { crumbs[$0].name.isHidden }
        let folders = hidden.reversed().map { (segments[$0].title, segments[$0].url) }
        popUp(folders, emptyTitle: "", below: overflow)
    }

    @objc private func showSubfolders(_ button: NSButton) {
        guard segments.indices.contains(button.tag) else { return }
        let url = segments[button.tag].url
        let showHidden = showsHidden()
        menuRequest += 1
        let request = menuRequest
        Task {
            let folders = await Self.subfolders(of: url, showHidden: showHidden)
            // A menu tracks in a nested run loop, which must not sit inside a main actor job.
            RunLoop.main.perform { [weak self] in
                MainActor.assumeIsolated {
                    // Another menu may have been asked for, or the breadcrumbs replaced or hidden.
                    guard let self, request == self.menuRequest, button.superview === self, !button.isHidden
                    else { return }
                    self.popUp(folders.map { ($0.name, $0.url) }, emptyTitle: "No folders", below: button)
                }
            }
            // Queuing the block does not wake an idle run loop.
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    private func popUp(_ folders: [(title: String, url: URL)], emptyTitle: String, below view: NSView) {
        let image = NSWorkspace.shared.icon(for: .folder)
        image.size = NSSize(width: 16, height: 16)
        let menu = NSMenu()
        for folder in folders {
            let item = NSMenuItem(title: folder.title, action: #selector(selectFolder), keyEquivalent: "")
            item.target = self
            item.representedObject = folder.url
            item.image = image
            menu.addItem(item)
        }
        // Without an action the item is shown disabled.
        if folders.isEmpty { menu.addItem(withTitle: emptyTitle, action: nil, keyEquivalent: "") }
        let below = view.isFlipped ? view.bounds.maxY + 4 : -4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: view)
    }

    @objc private func selectFolder(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { onNavigate?(url) }
    }

    // MARK: - Off the main thread

    @concurrent private static func segments(of folder: URL) async -> [PathSegment] {
        PathParser.segments(for: folder)
    }

    @concurrent private static func resolve(_ text: String, relativeTo base: URL) async -> PathResolution {
        PathParser.resolve(text, relativeTo: base)
    }

    @concurrent private static func subfolders(of folder: URL, showHidden: Bool) async -> [FileItem] {
        let items = (try? DirectoryLister.listNames(folder, showHidden: showHidden)) ?? []
        return items.filter(\.isDirectory)
            .sorted(by: FileSortDescriptor(key: .name, ascending: true, foldersFirst: true))
    }
}
