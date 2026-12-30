import AppKit

/// The sidebar beside the content, with the width and collapsing of the sidebar.
@MainActor final class SidebarSplit: NSObject, NSSplitViewDelegate {
    private static let widths: ClosedRange<CGFloat> = 140...320
    private static let defaultWidth: CGFloat = 180
    private static let widthKey = "sidebarWidth"
    private static let collapsedKey = "sidebarCollapsed"

    let view = NSSplitView()
    private let sidebar: NSView
    /// False in UI tests, which neither read nor write the user's layout.
    private let persists: Bool
    /// The width to come back to.
    private var width = SidebarSplit.defaultWidth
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
    }

    var isCollapsed: Bool { view.isSubviewCollapsed(sidebar) }

    /// Applies the saved layout. The split view must have its size by now.
    func restore() {
        var collapsed = false
        if persists {
            let saved = UserDefaults.standard.double(forKey: Self.widthKey)
            if saved > 0 { width = min(max(saved, Self.widths.lowerBound), Self.widths.upperBound) }
            collapsed = UserDefaults.standard.bool(forKey: Self.collapsedKey)
        }
        view.setPosition(width, ofDividerAt: 0)
        if collapsed { setCollapsed(true) }
        isRestored = true
    }

    func toggle() {
        setCollapsed(!isCollapsed)
    }

    private func setCollapsed(_ collapsed: Bool) {
        // The width to restore must be taken before hiding changes it.
        let width = width
        sidebar.isHidden = collapsed
        view.adjustSubviews()
        if !collapsed { view.setPosition(width, ofDividerAt: 0) }
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard isRestored else { return }
        let collapsed = isCollapsed
        if !collapsed, Self.widths.contains(sidebar.frame.width) { width = sidebar.frame.width }
        guard persists else { return }
        UserDefaults.standard.set(collapsed, forKey: Self.collapsedKey)
        UserDefaults.standard.set(Double(width), forKey: Self.widthKey)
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
