import ExplorerCore
import Foundation

/// Words the selection and its size, adding up folders in the background.
@MainActor final class SelectionSizer {
    var onChange: ((String) -> Void)?
    private var selected: Set<FileItem> = []
    /// The one running sum; a new selection cancels it.
    private var task: Task<Void, Never>?

    func show(_ items: [FileItem]) {
        // The same items again, as after a re-sort, keep the sum that is shown or under way.
        let new = Set(items)
        guard new != selected else { return }
        selected = new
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
        selected = []
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
