import AppKit

/// Says when the divider is pressed, which is how a drag of it starts.
private final class DividerSplitView: NSSplitView {
    var onDividerPress: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        // The panes keep their own clicks, so this one is on the divider.
        onDividerPress?()
        super.mouseDown(with: event)
    }
}

/// The sidebar beside the content, with the width and collapsing of the sidebar.
@MainActor final class SidebarSplit: NSObject, NSSplitViewDelegate {
    private static let widths: ClosedRange<CGFloat> = 140...320
    private static let defaultWidth: CGFloat = 180
    private static let widthKey = "sidebarWidth"
    private static let collapsedKey = "sidebarCollapsed"

    let view: NSSplitView = DividerSplitView()
    /// The sidebar has just been hidden, by whatever means.
    var onCollapse: (() -> Void)?
    private let sidebar: NSView
    /// False in UI tests, which neither read nor write the user's layout.
    private let persists: Bool
    /// The width to come back to.
    private var width = SidebarSplit.defaultWidth
    /// The width when the divider was last pressed; a drag that collapses passes through narrower ones.
    private var widthBeforeDrag: CGFloat?
    /// What is saved, so as to write only changes.
    private var savedWidth: CGFloat?
    private var savedCollapsed: Bool?
    private var wasCollapsed = false
    /// Sizes before `restore` are not the user's.
    private var isRestored = false

    init(sidebar: NSView, content: NSView, persists: Bool) {
        self.sidebar = sidebar
        self.persists = persists
        super.init()
        view.isVertical = true
        view.dividerStyle = .thin
        view.addArrangedSubview(sidebar)
        view.addArrangedSubview(content)
        view.delegate = self
        (view as? DividerSplitView)?.onDividerPress = { [weak self] in
            guard let self, !isCollapsed else { return }
            widthBeforeDrag = sidebar.frame.width
        }
    }

    var isCollapsed: Bool { view.isSubviewCollapsed(sidebar) }

    /// Applies the saved layout. The split view must have its size by now.
    func restore() {
        if persists {
            savedWidth = (UserDefaults.standard.object(forKey: Self.widthKey) as? Double).map { CGFloat($0) }
            savedCollapsed = UserDefaults.standard.object(forKey: Self.collapsedKey) as? Bool
            if let savedWidth { width = min(max(savedWidth, Self.widths.lowerBound), Self.widths.upperBound) }
        }
        view.setPosition(width, ofDividerAt: 0)
        if savedCollapsed == true { setCollapsed(true) }
        wasCollapsed = isCollapsed
        isRestored = true
    }

    func toggle() {
        setCollapsed(!isCollapsed)
    }

    private func setCollapsed(_ collapsed: Bool) {
        // The width to restore must be taken before hiding changes it.
        let width = width
        widthBeforeDrag = nil
        sidebar.isHidden = collapsed
        view.adjustSubviews()
        if !collapsed { view.setPosition(width, ofDividerAt: 0) }
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard isRestored else { return }
        let collapsed = isCollapsed
        if collapsed {
            width = widthBeforeDrag ?? width
        } else if Self.widths.contains(sidebar.frame.width) {
            width = sidebar.frame.width
        }
        save(collapsed: collapsed)
        if collapsed, !wasCollapsed { onCollapse?() }
        wasCollapsed = collapsed
    }

    private func save(collapsed: Bool) {
        guard persists else { return }
        if collapsed != savedCollapsed {
            savedCollapsed = collapsed
            UserDefaults.standard.set(collapsed, forKey: Self.collapsedKey)
        }
        if width != savedWidth {
            savedWidth = width
            UserDefaults.standard.set(Double(width), forKey: Self.widthKey)
        }
    }

    func splitView(
        _ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        Self.widths.lowerBound
    }

    func splitView(
        _ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        Self.widths.upperBound
    }

    /// Dragging well below the minimum hides the sidebar.
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        subview === sidebar
    }

    /// Resizing the window leaves the sidebar's width alone.
    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        view !== sidebar
    }

    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        isCollapsed
    }
}
