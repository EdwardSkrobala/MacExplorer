import AppKit

/// Says when volumes are mounted, unmounted or renamed.
@MainActor final class VolumeMonitor: NSObject {
    /// `unmounted` is the volume that has just gone, if that is what happened.
    var onChange: ((_ unmounted: URL?) -> Void)?

    override init() {
        super.init()
        // Posted on the main thread. An observer registered this way is dropped when it dies.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        center.addObserver(
            self, selector: #selector(unmounted), name: NSWorkspace.didUnmountNotification, object: nil
        )
    }

    @objc private func changed(_ notification: Notification) {
        onChange?(nil)
    }

    @objc private func unmounted(_ notification: Notification) {
        onChange?(notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)
    }
}
