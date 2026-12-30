import AppKit

/// The window shell: tab strip, nav row and content, top to bottom.
final class BrowserWindowController: NSWindowController {
    private let tabStrip = TabStripView()
    private let navRow = NSVisualEffectView()
    private let content = NSBox()

    init(start: URL) {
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

        // Display names need a metadata fetch, which the main thread must not do.
        let title = start.lastPathComponent.replacingOccurrences(of: ":", with: "/")
        window.title = title
        tabStrip.title = title
        layoutViews(in: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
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

        NSLayoutConstraint.activate([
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
