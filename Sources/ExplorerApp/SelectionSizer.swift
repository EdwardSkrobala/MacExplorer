import ExplorerCore
import Foundation

/// Words the selection and its size, adding up folders in the background.
@MainActor final class SelectionSizer {
    var onChange: ((String) -> Void)?
    /// What the text is about. By URL, so that new metadata or a folder's new date is not a new
    /// selection. Nil if the next selection is to be worded afresh, whatever it is.
    private var selected: Set<URL>? = []
    /// The file sizes last seen among them.
    private var fileSizes: [URL: Int64] = [:]
    /// False if the shown text leaves out the size of a folder.
    private var isComplete = true
    /// The one running sum; a new selection cancels it.
    private var task: Task<Void, Never>?

    /// Folders are only added up for a selection the user made; otherwise navigating alone would
    /// read whole trees, and could raise privacy prompts.
    func show(_ items: [FileItem], isUsers: Bool) {
        let new = Set(items.map(\.url))
        let known = Dictionary(
            items.compactMap { item in item.size.map { (item.url, $0) } }, uniquingKeysWith: { first, _ in first }
        )
        let changed = known.contains { url, size in fileSizes[url].map { $0 != size } ?? false }
        let hasFolder = items.contains { $0.isDirectory || $0.isPackage }
        fileSizes = known
        // The same items again, as after a re-sort or reload, keep the sum of their folders that is
        // shown or under way. Anything else costs nothing to word again.
        if new == selected, hasFolder, isComplete, !changed { return }
        selected = new
        isComplete = true
        cancel()

        guard !items.isEmpty else {
            onChange?("")
            return
        }
        let count = items.count == 1 ? "1 item selected" : "\(items.count.formatted()) items selected"
        let publish = { [weak self] (size: String) in _ = self?.onChange?("\(count)  \(size)") }

        // Folders and packages have no size of their own, nor do files whose metadata is still loading.
        let sizes = items.compactMap(\.size)
        if sizes.count == items.count {
            publish(Formatters.size(bytes: sizes.reduce(0, +)))
            return
        }
        guard isUsers else {
            isComplete = false
            // The files alone; nothing, not even zero, if no size is known.
            if sizes.isEmpty {
                onChange?(count)
            } else {
                publish(Formatters.size(bytes: sizes.reduce(0, +)))
            }
            return
        }
        publish("Calculating…")
        let urls = items.map(\.url)
        task = Task {
            // Only cancellation makes it throw.
            guard let total = try? await SizeCalculator.totalSize(of: urls), !Task.isCancelled else { return }
            publish(Formatters.size(bytes: total))
        }
    }

    /// Makes the next `show` add up again, even for the same items.
    func forget() {
        cancel()
        selected = nil
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
