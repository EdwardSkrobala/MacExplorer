import AppKit
import ExplorerCore

/// One running operation, from start to end: what the progress panel lists and the sheets ask for.
@MainActor final class OperationRun {
    let title: String
    weak var window: NSWindow?
    private(set) var handle: OperationHandle?
    private(set) var isCancelled = false
    var progress: OperationProgress?
    /// The sheet the operation is waiting on.
    var sheet: NSWindow?
    /// Lists the run once it has taken long enough to be worth showing.
    var reveal: Task<Void, Never>?

    init(title: String, window: NSWindow) {
        self.title = title
        self.window = window
    }

    func attach(_ handle: OperationHandle) {
        self.handle = handle
        if isCancelled { handle.cancel() }
    }

    /// Also takes down the question being asked, so that the operation can end.
    func cancel() {
        isCancelled = true
        handle?.cancel()
        guard let sheet else { return }
        if NSApp.modalWindow == sheet {
            // Unlike stopModal, takes effect when not called from the alert's own events.
            NSApp.abortModal()
        } else {
            // A sheet still waiting its turn has no parent yet.
            (sheet.sheetParent ?? window)?.endSheet(sheet, returnCode: .abort)
        }
    }
}

/// The words of the progress panel.
enum ProgressText {
    static func title(_ operation: FileOperation) -> String {
        func items(_ urls: [URL]) -> String {
            urls.count == 1 ? "\u{201C}\(urls[0].lastPathComponent)\u{201D}" : "\(urls.count.formatted()) items"
        }
        // Not a switch: other operations fall through to the last line.
        if case let .copy(urls, folder) = operation { return "Copying \(items(urls)) to \(folder.lastPathComponent)" }
        if case let .move(urls, folder) = operation { return "Moving \(items(urls)) to \(folder.lastPathComponent)" }
        if case let .trash(urls) = operation { return "Moving \(items(urls)) to Trash" }
        if case let .deletePermanently(urls) = operation { return "Deleting \(items(urls))" }
        if case let .duplicate(urls) = operation { return "Duplicating \(items(urls))" }
        if case let .mergeInto(source, target) = operation {
            return "Merging \u{201C}\(source.lastPathComponent)\u{201D} into \u{201C}\(target.lastPathComponent)\u{201D}"
        }
        if case let .compress(urls, _) = operation { return "Compressing \(items(urls))" }
        if case let .extract(archive) = operation { return "Extracting \(items([archive]))" }
        if case let .batchRename(renames) = operation { return "Renaming \(items(renames.map(\.0)))" }
        return "Working\u{2026}"
    }

    /// "1.2 GB of 4 GB — About 2 minutes"; counted in items where there are no bytes to copy.
    @MainActor static func detail(_ progress: OperationProgress) -> String {
        var text: String
        // Only the size of what is read is known.
        if progress.isIndeterminate {
            return progress.totalBytes > 0 ? Formatters.size(bytes: progress.totalBytes) : ""
        }
        if progress.totalBytes > 0 {
            text = "\(Formatters.size(bytes: progress.completedBytes)) of \(Formatters.size(bytes: progress.totalBytes))"
        } else if progress.totalItems > 0 {
            text = "\(progress.completedItems.formatted()) of \(progress.totalItems.formatted()) items"
        } else {
            return ""
        }
        if let eta = progress.eta { text += " \u{2014} \(remaining(eta))" }
        return text
    }

    static func remaining(_ seconds: TimeInterval) -> String {
        func about(_ count: Int, _ unit: String) -> String { "About \(count) \(unit)\(count == 1 ? "" : "s")" }
        if seconds < 5 { return "A few seconds" }
        if seconds < 55 { return about(Int((seconds / 5).rounded()) * 5, "second") }
        if seconds < 3570 { return about(max(1, Int((seconds / 60).rounded())), "minute") }
        return about(max(1, Int((seconds / 3600).rounded())), "hour")
    }

    static func fraction(_ progress: OperationProgress) -> Double? {
        if progress.isIndeterminate { return nil }
        if progress.totalBytes > 0 { return Double(progress.completedBytes) / Double(progress.totalBytes) }
        if progress.totalItems > 0 { return Double(progress.completedItems) / Double(progress.totalItems) }
        return nil
    }
}

private final class ProgressRow: NSStackView {
    private let bar = NSProgressIndicator()
    private let detail = NSTextField(labelWithString: "")
    private let run: OperationRun
    private var cancelButton: NSButton?

    init(_ run: OperationRun) {
        self.run = run
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4

        let title = NSTextField(labelWithString: run.title)
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setAccessibilityIdentifier("operationTitle")
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.setAccessibilityIdentifier("operationDetail")
        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        let cancel = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Cancel") ?? NSImage(),
            target: self, action: #selector(cancelRun)
        )
        cancel.isBordered = false
        cancel.setAccessibilityIdentifier("cancelOperation")
        cancelButton = cancel

        let line = NSStackView(views: [bar, cancel])
        line.spacing = 8
        for view in [title, line, detail] { addArrangedSubview(view) }
        title.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        line.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update() {
        guard !run.isCancelled, let progress = run.progress else { return }
        detail.stringValue = ProgressText.detail(progress)
        guard let fraction = ProgressText.fraction(progress) else {
            if !bar.isIndeterminate {
                bar.isIndeterminate = true
                bar.startAnimation(nil)
            }
            return
        }
        if bar.isIndeterminate {
            bar.stopAnimation(nil)
            bar.isIndeterminate = false
        }
        bar.doubleValue = fraction
    }

    @objc private func cancelRun() {
        run.cancel()
        cancelButton?.isEnabled = false
        detail.stringValue = "Cancelling\u{2026}"
    }
}

/// The floating window listing the operations under way; hidden while there are none.
@MainActor final class ProgressPanelController {
    private static let width: CGFloat = 380
    private static let margin: CGFloat = 12

    private var panel: NSPanel?
    private let stack = NSStackView()
    private var rows: [ObjectIdentifier: ProgressRow] = [:]

    func add(_ run: OperationRun) {
        let panel = panel ?? makePanel()
        let row = ProgressRow(run)
        rows[ObjectIdentifier(run)] = row
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.margin).isActive = true
        row.update()
        resize(panel)
        guard !panel.isVisible else { return }
        // Low in the window, clear of the sheets that hang from its top.
        if let frame = run.window?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width - 24, y: frame.minY + 40))
        }
        // Without taking the keys from the window.
        panel.orderFront(nil)
    }

    func update(_ run: OperationRun) {
        rows[ObjectIdentifier(run)]?.update()
    }

    func remove(_ run: OperationRun) {
        guard let row = rows.removeValue(forKey: ObjectIdentifier(run)), let panel else { return }
        row.removeFromSuperview()
        if rows.isEmpty { panel.orderOut(nil) } else { resize(panel) }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 80),
            styleMask: [.titled, .utilityWindow], backing: .buffered, defer: true
        )
        panel.title = "File Operations"
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        // Stays in sight while another app is in front, but not on top of it.
        panel.hidesOnDeactivate = false
        panel.level = NSApp.isActive ? .floating : .normal
        for (name, level) in [
            (NSApplication.didBecomeActiveNotification, NSWindow.Level.floating),
            (NSApplication.didResignActiveNotification, .normal),
        ] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak panel] _ in
                MainActor.assumeIsolated { panel?.level = level }
            }
        }
        panel.setAccessibilityIdentifier("operationProgress")

        stack.orientation = .vertical
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: Self.margin, left: Self.margin, bottom: Self.margin, right: Self.margin)
        panel.contentView = stack
        self.panel = panel
        return panel
    }

    private func resize(_ panel: NSPanel) {
        stack.layoutSubtreeIfNeeded()
        let top = panel.frame.maxY
        panel.setContentSize(NSSize(width: Self.width, height: stack.fittingSize.height))
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: top - panel.frame.height))
    }
}
