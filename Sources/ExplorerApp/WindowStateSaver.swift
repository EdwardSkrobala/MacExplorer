import ExplorerCore
import Foundation

/// Keeps where the windows were in the `windowState` default: at most one write a second, each
/// of the whole value.
@MainActor final class WindowStateSaver {
    static let key = "windowState"
    private static let interval = Duration.seconds(1)

    private let defaults: UserDefaults
    /// Where the window is now.
    var snapshot: (() -> WindowState?)?
    private var scheduled: Task<Void, Never>?
    /// What is stored, so as to write only changes.
    private var stored: Data?

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The window to restore; nil if there is none, or what is stored cannot be read.
    func load() -> WindowState? {
        stored = defaults.data(forKey: Self.key)
        return stored.flatMap(WindowState.decode)?.first
    }

    /// Saves after a moment, together with whatever else changes until then.
    func scheduleSave() {
        guard scheduled == nil else { return }
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: Self.interval)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        scheduled?.cancel()
        scheduled = nil
        guard let state = snapshot?() else { return }
        let data = WindowState.encode([state])
        guard data != stored else { return }
        stored = data
        defaults.set(data, forKey: Self.key)
    }
}
