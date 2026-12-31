import ExplorerCore
import Foundation

/// Each folder's own sort and columns, where they differ from the default ones.
@MainActor final class FolderViews {
    private static let saved = FolderViewStore()

    private let store: FolderViewStore
    private let persists: Bool
    private var saving: Task<Void, Never>?
    /// False until the file has been read, which the main thread must not do.
    private(set) var isReady: Bool
    private(set) var defaultColumns: ColumnLayout

    init(persists: Bool) {
        self.persists = persists
        // Without `persists`, a file that is never there nor written.
        store = persists ? Self.saved : FolderViewStore(
            file: FileManager.default.temporaryDirectory.appending(path: "none-\(UUID().uuidString)")
        )
        defaultColumns = persists ? ColumnLayout.saved() : .default
        isReady = !persists
    }

    func load(then ready: @escaping () -> Void) {
        // Shared by the tabs, so it may have been read for another.
        guard !isReady else { return ready() }
        Task {
            await Task.detached { [store] in _ = store.view(for: .homeDirectory) }.value
            isReady = true
            ready()
        }
    }

    func view(for folder: URL) -> FolderView? {
        isReady ? store.view(for: folder) : nil
    }

    func remember(_ sort: FileSortDescriptor, _ columns: ColumnLayout, for folder: URL) {
        guard isReady else { return }
        let columns = FolderColumns(order: columns.order, widths: columns.widths, hidden: columns.hidden)
        store.setView(FolderView(sort: sort, columns: columns), for: folder)
        scheduleSave()
    }

    func reset(_ folder: URL) {
        guard isReady else { return }
        store.reset(folder)
        scheduleSave()
    }

    /// The default becomes this, and no folder keeps a view of its own.
    func applyToAll(_ columns: ColumnLayout) {
        guard isReady else { return }
        defaultColumns = columns
        if persists { columns.save() }
        store.resetAll()
        scheduleSave()
    }

    /// Writes at once, for quitting and closing.
    func flush() {
        saving?.cancel()
        if persists { try? store.save() }
    }

    private func scheduleSave() {
        guard persists else { return }
        saving?.cancel()
        saving = Task { [store] in
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            await Task.detached { try? store.save() }.value
        }
    }
}
