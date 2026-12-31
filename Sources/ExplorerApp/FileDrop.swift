import AppKit
import ExplorerCore

/// A drag of files over one of the drop targets.
@MainActor enum FileDrop {
    struct Plan {
        let sources: [URL]
        let folder: URL
        let operation: DropOperation
        /// What to answer the drag with, which also sets the pointer's badge.
        let drag: NSDragOperation
    }

    static func sources(_ info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    static func plan(_ info: any NSDraggingInfo, into folder: URL) -> Plan? {
        let sources = sources(info)
        let keys = NSEvent.modifierFlags
        guard let operation = DropPolicy.operation(
            sources: sources, into: folder, mounts: mounts(),
            option: keys.contains(.option), command: keys.contains(.command)
        ) else { return nil }
        let allowed = info.draggingSourceOperationMask
        let drag: NSDragOperation
        switch operation {
        case .copy:
            guard allowed.contains(.copy) else { return nil }
            drag = .copy
        case .move:
            // Finder offers a move as "generic".
            guard !allowed.isDisjoint(with: [.move, .generic]) else { return nil }
            drag = allowed.contains(.move) ? .move : .generic
        }
        return Plan(sources: sources, folder: folder, operation: operation, drag: drag)
    }

    /// From the kernel's table, without waiting for any volume.
    private static func mounts() -> [String] {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return [] }
        defer { free(list) }
        return (0..<Int(count)).map { index in
            withUnsafeBytes(of: list[index].f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
    }
}

/// Opens a folder that a drag has rested on.
@MainActor final class SpringLoader {
    private static let delay = Duration.milliseconds(700)
    private var path: String?
    private var timer: Task<Void, Never>?

    /// The drag is over `folder`, or over nothing that opens. One of the dragged items does not.
    func hover(_ folder: URL?, dragging info: any NSDraggingInfo, open: @escaping (URL) -> Void) {
        let target = folder.flatMap { DropPolicy.isInside($0, FileDrop.sources(info)) ? nil : $0 }
        guard target?.lexicalPath != path else { return }
        cancel()
        guard let target else { return }
        path = target.lexicalPath
        timer = Task {
            guard (try? await Task.sleep(for: Self.delay)) != nil, !Task.isCancelled else { return }
            open(target)
        }
    }

    func cancel() {
        timer?.cancel()
        timer = nil
        path = nil
    }
}
