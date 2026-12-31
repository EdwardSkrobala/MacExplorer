import AppKit
import ExplorerCore

/// The bar under the content: item count, selection with its size, and free space on the volume.
final class StatusBarView: NSVisualEffectView {
    private static let freeSpaceInterval = Duration.seconds(30)

    private let items = StatusBarView.label("statusItems")
    private let selection = StatusBarView.label("statusSelection")
    private let working = StatusBarView.label("statusWorking")
    private let awake = StatusBarView.label("statusAwake")
    private let free = StatusBarView.label("statusFree")
    private var folder: URL?
    /// Bumped by every free-space read, so a slow one cannot overwrite a newer one.
    private var generation = 0
    private var periodicRefresh: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        material = .headerView
        blendingMode = .withinWindow
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("statusBar")

        let separator = NSBox()
        separator.boxType = .separator
        for view in [separator, items, selection, working, awake, free] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for label in [items, selection, working, awake, free] {
            label.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            items.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            selection.leadingAnchor.constraint(equalTo: items.trailingAnchor, constant: 24),
            selection.trailingAnchor.constraint(lessThanOrEqualTo: working.leadingAnchor, constant: -24),
            working.trailingAnchor.constraint(equalTo: awake.leadingAnchor, constant: -12),
            awake.trailingAnchor.constraint(equalTo: free.leadingAnchor, constant: -24),
            free.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private static func label(_ identifier: String) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        // A long text must not widen the window.
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setAccessibilityIdentifier(identifier)
        return label
    }

    func showWorking(_ isWorking: Bool) {
        working.stringValue = isWorking ? "Working\u{2026}" : ""
    }

    func showAwake(_ isAwake: Bool) {
        awake.stringValue = isAwake ? "Awake" : ""
    }

    /// Nil shows nothing, as for a folder that could not be listed.
    func showItemCount(_ count: Int?) {
        guard let count else {
            items.stringValue = ""
            return
        }
        items.stringValue = count == 1 ? "1 item" : "\(count.formatted()) items"
    }

    func showSelection(_ text: String) {
        selection.stringValue = text
    }

    /// Free space is read again if `folder` is not the one already shown.
    func show(_ folder: URL) {
        guard folder != self.folder else { return }
        self.folder = folder
        refreshFreeSpace()
    }

    /// Reads the free space off the main thread; the old text stays until it is known.
    func refreshFreeSpace() {
        guard let folder else { return }
        generation += 1
        let generation = generation
        Task {
            let info = await Self.volume(of: folder)
            guard generation == self.generation else { return }
            free.stringValue = info.map {
                "\(Formatters.size(bytes: $0.availableBytes)) available on \($0.name)"
            } ?? ""
        }
    }

    /// Reads the free space now and then, until told to stop.
    func setRefreshesPeriodically(_ refreshes: Bool) {
        periodicRefresh?.cancel()
        periodicRefresh = nil
        guard refreshes else { return }
        refreshFreeSpace()
        periodicRefresh = Task { [weak self] in
            while (try? await Task.sleep(for: Self.freeSpaceInterval)) != nil {
                self?.refreshFreeSpace()
            }
        }
    }

    @concurrent private static func volume(of folder: URL) async -> VolumeInfo? {
        try? VolumeInfo.of(folder)
    }
}
