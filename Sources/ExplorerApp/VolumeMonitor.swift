import AppKit

/// Says when volumes are mounted, unmounted or renamed.
@MainActor final class VolumeMonitor: NSObject {
    /// `unmounted` is the volume that has just gone, if that is what happened.
    var onChange: ((_ unmounted: URL?) -> Void)?
    /// A volume has moved to another mount point. Followed by `onChange`.
    var onRename: ((_ old: URL, _ new: URL) -> Void)?

    private static let renameSettles = Duration.milliseconds(1500)

    override init() {
        super.init()
        // Posted on the main thread. An observer registered this way is dropped when it dies.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(changed), name: NSWorkspace.didMountNotification, object: nil)
        center.addObserver(
            self, selector: #selector(renamed), name: NSWorkspace.didRenameVolumeNotification, object: nil
        )
        center.addObserver(
            self, selector: #selector(unmounted), name: NSWorkspace.didUnmountNotification, object: nil
        )
    }

    @objc private func changed(_ notification: Notification) {
        onChange?(nil)
    }

    @objc private func renamed(_ notification: Notification) {
        if let old = notification.userInfo?[NSWorkspace.oldVolumeURLUserInfoKey] as? URL,
           let new = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL {
            onRename?(old, new)
        }
        onChange?(nil)
        // For a moment Foundation may still answer with the old name, or fail to find the
        // volume, so whatever was read just now is read once more.
        Task { [weak self] in
            try? await Task.sleep(for: Self.renameSettles)
            self?.onChange?(nil)
        }
    }

    @objc private func unmounted(_ notification: Notification) {
        onChange?(notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)
    }
}
