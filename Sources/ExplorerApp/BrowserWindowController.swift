import AppKit
import ExplorerCore

/// The window shell: tab strip, nav row and content, top to bottom.
final class BrowserWindowController: NSWindowController {
    private let tabStrip = TabStripView()
    private let navRow = NSVisualEffectView()
    private let content = NSBox()
    /// Stands in for the address bar: the current path as plain text.
    private let addressBar = NSTextField(labelWithString: "")
    private let state: BrowserState
    private let fileTable: FileTableViewController
    private var isShowingAlert = false

    init(start: URL, persists: Bool) {
        state = BrowserState(start: start, persists: persists)
        fileTable = FileTableViewController(state: state)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 640, height: 400)
        super.init(window: window)
        shouldCascadeWindows = false

        layoutViews(in: window)
        showLocation()
        state.onChange = { [weak self] in
            self?.showLocation()
            self?.fileTable.update()
        }
        state.onBrokenLink = { [weak self] in self?.showBrokenLinkAlert() }
        state.reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// One alert, however many broken links were opened at once.
    private func showBrokenLinkAlert() {
        guard !isShowingAlert, let window else { return }
        isShowingAlert = true
        let alert = NSAlert()
        alert.messageText = "The item can't be opened because the original can't be found."
        alert.beginSheetModal(for: window) { [weak self] _ in self?.isShowingAlert = false }
    }

    private func showLocation() {
        let folder = state.history.current
        // Display names need a metadata fetch, which the main thread must not do.
        let title = folder.lastPathComponent.replacingOccurrences(of: ":", with: "/")
        window?.title = title
        tabStrip.title = title
        addressBar.stringValue = folder.standardizedFileURL.path
    }

    private func layoutViews(in window: NSWindow) {
        guard let root = window.contentView else { return }
        navRow.material = .headerView
        navRow.blendingMode = .withinWindow
        content.boxType = .custom
        content.titlePosition = .noTitle
        content.borderWidth = 0
        content.contentViewMargins = .zero
        content.fillColor = .controlBackgroundColor
        for (view, identifier) in [(navRow as NSView, "navRow"), (content, "content")] {
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.group)
            view.setAccessibilityIdentifier(identifier)
        }

        for view in [tabStrip, navRow, content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
        }
        // Finder's hairline under the toolbar; the two backgrounds alone are nearly identical in dark mode.
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(separator)

        content.contentView = fileTable.view

        addressBar.lineBreakMode = .byTruncatingHead
        addressBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addressBar.setAccessibilityIdentifier("addressBar")
        addressBar.translatesAutoresizingMaskIntoConstraints = false
        navRow.addSubview(addressBar)

        NSLayoutConstraint.activate([
            addressBar.leadingAnchor.constraint(equalTo: navRow.leadingAnchor, constant: 12),
            addressBar.trailingAnchor.constraint(lessThanOrEqualTo: navRow.trailingAnchor, constant: -12),
            addressBar.centerYAnchor.constraint(equalTo: navRow.centerYAnchor),
            separator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: navRow.bottomAnchor),
            tabStrip.topAnchor.constraint(equalTo: root.topAnchor),
            tabStrip.heightAnchor.constraint(equalToConstant: 36),
            navRow.topAnchor.constraint(equalTo: tabStrip.bottomAnchor),
            navRow.heightAnchor.constraint(equalToConstant: 40),
            content.topAnchor.constraint(equalTo: navRow.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
    }
}
