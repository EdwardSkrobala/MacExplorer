import Foundation

private typealias FS = FileSystem

/// The work of one operation. Used by a single task.
///
/// No item of the user's is ever removed here except: by `deletePermanently`, and by a move
/// across volumes once the item's copy is in place and verified. A copy is made under a temporary
/// name and renamed into place, so no partial item appears under a real name.
final class FileOperationEngine {
    private enum Mode { case copy, move }
    /// Something turned up at a free target before the item could be put there.
    private struct Collision: Error {}
    /// A rename found that it cannot reach the target's volume.
    private struct CrossesVolumes: Error {}

    private let flag: CancelFlag
    private let progress: AsyncStream<OperationProgress>.Continuation
    private let conflicts: ConflictResolver
    private let errorResolver: ErrorResolver
    private let allowClone: Bool
    private let hooks: EngineHooks
    /// Looked up when something is first to be removed, then kept for the operation.
    private lazy var protection = FS.Protection(home: hooks.home ?? NSHomeDirectory(), user: hooks.user ?? getuid())

    private var steps: [RecordedStep] = []
    /// Where a revert has made new items.
    private var rebuilt: [String] = []
    private var created: [URL] = []
    private var errors: [OperationError] = []
    private var stickyChoice: ConflictChoice?
    private var skipAllErrors = false
    /// Packages whose source could be removed only in part, so whose copy must be kept.
    private var partialRemovals = 0
    /// The operation's own items that were done, and whether any was done only in part.
    private var finished: [URL] = []
    private var partlyDone = false
    /// Folders made again by a revert, whose attributes go on once their contents are back.
    private var recreated: [(path: String, attributes: FolderAttributes)] = []

    private var totalBytes: Int64 = 0
    private var totalItems = 0
    private var doneBytes: Int64 = 0
    private var doneItems = 0
    private var reportedBytes: Int64 = 0
    private var currentName = ""
    private var isIndeterminate = false
    private let start = ContinuousClock.now
    private var lastReport: ContinuousClock.Instant?

    init(
        flag: CancelFlag, progress: AsyncStream<OperationProgress>.Continuation,
        conflicts: @escaping ConflictResolver, errors: @escaping ErrorResolver,
        allowClone: Bool, hooks: EngineHooks
    ) {
        self.flag = flag
        self.progress = progress
        self.conflicts = conflicts
        self.errorResolver = errors
        self.allowClone = allowClone
        self.hooks = hooks
    }

    func run(_ operation: FileOperation) async -> OperationResult {
        do {
            switch operation {
            case let .copy(sources, folder): try await transfer(sources, to: folder, mode: .copy)
            case let .move(sources, folder): try await transfer(sources, to: folder, mode: .move)
            case let .trash(items): try await trash(items)
            case let .deletePermanently(items): try await delete(items)
            case let .createFolder(folder, name): try await createFolder(in: folder, name: name)
            case let .createFile(folder, name, template):
                try await createFile(in: folder, name: name, template: template)
            case let .rename(item, newName): try await rename(item, to: newName)
            case let .duplicate(items): try await duplicate(items)
            case let .mergeInto(source, target): try await merge(source, into: target)
            case let .batchRename(renames):
                try await batchRename(renames.map { (FS.path($0.0), $0.1) })
            case let .compress(items, format): try await compress(items, format: format)
            case let .extract(archive): try await extract(archive)
            case let .setTags(changes): try await setTags(changes)
            case let .setXattr(url, name, value): try await setXattr(url, name: name, value: value)
            case let .removeXattr(url, name): try await removeXattr(url, name: name)
            }
        } catch {
            // Only cancellation gets this far; what was done is recorded.
            return result(title: operation.title, cancelled: true, redo: narrowed(operation))
        }
        report(force: true)
        return result(
            title: operation.title, cancelled: false, redo: errors.isEmpty ? operation : narrowed(operation)
        )
    }

    private func result(title: String, cancelled: Bool, redo: FileOperation? = nil) -> OperationResult {
        OperationResult(
            created: created, undo: steps.isEmpty ? nil : UndoRecord(title: title, recorded: steps),
            errors: errors, cancelled: cancelled, redo: redo, rebuilt: rebuilt
        )
    }

    /// Runs the work on one of the operation's own items, noting how much of it got done.
    private func item(_ url: URL, _ work: () async throws -> Bool) async rethrows {
        let mark = steps.count
        var done = false
        defer {
            if steps.count > mark {
                if done { finished.append(url) } else { partlyDone = true }
            }
        }
        done = try await work()
    }

    /// `operation`, which fell short, cut down to what it did.
    private func narrowed(_ operation: FileOperation) -> FileOperation? {
        let some = partlyDone || finished.isEmpty ? nil : finished
        return switch operation {
        case let .copy(_, folder): some.map { .copy($0, to: folder) }
        case let .move(_, folder): some.map { .move($0, to: folder) }
        case .trash: some.map { .trash($0) }
        case .duplicate: some.map { .duplicate($0) }
        case let .setTags(changes): some.map { done in .setTags(changes.filter { done.contains($0.url) }) }
        // One item, done whole or not at all.
        case .createFolder, .createFile, .rename, .compress, .extract, .setXattr, .removeXattr: operation
        // All or none, so what is left after a failure is not the operation's to repeat.
        case .mergeInto, .deletePermanently, .batchRename: nil
        }
    }

    // MARK: - Undo

    /// Reverts `record` from its last step to its first, stopping at the first that fails. The
    /// result's `undo` holds only what this put in the Trash.
    func revert(_ record: UndoRecord) async -> OperationResult {
        var cancelled = false
        /// Errors over items left out of the revert, which do not stop it.
        var skipped = 0
        var redo: FileOperation?
        do {
            for step in record.steps { try count(step) }
            let recorded = Array(zip(record.steps, record.identities))
            // Renames made together are reverted together, as their names may depend on each other.
            let renames = record.steps.compactMap { step -> (String, String)? in
                guard case let .renameBack(from, to) = step else { return nil }
                return (FS.path(from), FS.name(FS.path(to)))
            }
            let together = !renames.isEmpty && renames.count == record.steps.count
            if together {
                var identities: [String: FileIdentity] = [:]
                for case let (.renameBack(from, _), identity?) in recorded {
                    identities[FS.path(from)] = identity
                }
                let present = revertible(renames, identities: identities)
                skipped = errors.count
                doneItems += renames.count - present.count
                let mark = steps.count
                defer { steps.removeSubrange(mark...) }
                try await batchRename(present)
                if errors.count == skipped, !present.isEmpty {
                    redo = .batchRename(present.map {
                        let original = FS.join(FS.parent($0.path), $0.name)
                        let isDirectory = FS.info(original).map(FS.isDirectory) ?? false
                        return (FS.url(original, isDirectory: isDirectory), FS.name($0.path))
                    })
                }
            }
            for (step, identity) in recorded.reversed() where !together {
                try checkCancelled()
                try await revert(step, of: identity)
                if !errors.isEmpty { break }
            }
        } catch {
            // A failure cancels too, and is told apart by its entry in `errors`.
            cancelled = errors.count == skipped
        }
        // Innermost first, as an outer folder's permissions could bar the way.
        for folder in recreated.reversed() {
            do {
                try folder.attributes.apply(to: folder.path)
            } catch {
                errors.append(OperationError(
                    url: FS.url(folder.path, isDirectory: true), message: error.localizedDescription
                ))
            }
        }
        report(force: true)
        return result(title: record.title, cancelled: cancelled, redo: redo)
    }

    /// The renames of a record that can still be undone. The others are reported: the item is
    /// gone, or something else has its old name, which may be an item that itself has to stay.
    private func revertible(
        _ renames: [(path: String, name: String)], identities: [String: FileIdentity]
    ) -> [(path: String, name: String)] {
        func skip(_ path: String, _ message: String) {
            let isDirectory = FS.info(path).map(FS.isDirectory) ?? false
            errors.append(OperationError(url: FS.url(path, isDirectory: isDirectory), message: message))
        }
        var present = renames.filter { rename in
            guard let found = FileIdentity(at: rename.path) else {
                skip(rename.path, "\u{201C}\(FS.name(rename.path))\u{201D} is no longer there.")
                return false
            }
            // All of these are renames back, which a plain file saved anew still takes.
            if let expected = identities[rename.path], expected != found,
               !(expected.isRegularFile && found.isRegularFile && expected.device == found.device) {
                skip(rename.path, Self.replacedMessage(rename.path))
                return false
            }
            return true
        }
        guard let first = present.first else { return [] }
        let caseSensitive = FS.isCaseSensitive(FS.parent(first.path))
        func key(_ path: String) -> String { caseSensitive ? path : path.lowercased() }
        while true {
            let moving = Set(present.map { key($0.path) })
            let blocked = present.firstIndex {
                let original = FS.join(FS.parent($0.path), $0.name)
                return !moving.contains(key(original)) && FS.info(original) != nil
            }
            guard let blocked else { return present }
            let rename = present.remove(at: blocked)
            skip(rename.path, "\u{201C}\(rename.name)\u{201D} already exists, so "
                + "\u{201C}\(FS.name(rename.path))\u{201D} keeps its name.")
        }
    }

    private static func replacedMessage(_ path: String) -> String {
        "\u{201C}\(FS.name(path))\u{201D} has since been replaced by another item, so it was left alone."
    }

    /// Adds a step to the progress totals: by bytes only if it has to copy.
    private func count(_ step: UndoStep) throws {
        switch step {
        case let .moveBack(from, to), let .restoreFromTrash(from, to):
            let source = FS.path(from)
            if let info = FS.info(source), let folder = FS.info(FS.parent(FS.path(to))), info.st_dev != folder.st_dev {
                let size = try measure(source)
                totalItems += size.items
                totalBytes += size.bytes
            } else {
                totalItems += 1
            }
        case .trashCreated, .renameBack, .recreateFolder, .restoreTags, .restoreXattr:
            totalItems += 1
        }
    }

    private func revert(_ step: UndoStep, of identity: FileIdentity?) async throws {
        // Never act on a different item that has taken the name. A missing one fails below.
        if let identity, let url = step.actsOn {
            let path = FS.path(url)
            let same: Void? = try await attempt(path) {
                if let found = FileIdentity(at: path), !identity.stillStands(for: step, found: found) {
                    throw FS.Failure(Self.replacedMessage(path))
                }
            }
            guard same != nil else { return }
        }
        switch step {
        case let .moveBack(from, to), let .restoreFromTrash(from, to):
            try await putBack(from, at: to)
        case let .trashCreated(url):
            let path = FS.path(url)
            currentName = FS.name(path)
            _ = try await attempt(path) { try moveToTrash(path) }
            finishItem(bytes: 0)
        case let .renameBack(from, to):
            let path = FS.path(from)
            currentName = FS.name(path)
            let mark = steps.count
            _ = try await attempt(path) { try renameItem(path, to: FS.name(FS.path(to))) }
            steps.removeSubrange(mark...)
            finishItem(bytes: 0)
        case let .restoreTags(url, snapshot):
            let path = FS.path(url)
            currentName = FS.name(path)
            _ = try await attempt(path) { try TagStore.restore(snapshot, to: path) }
            finishItem(bytes: 0)
        case let .restoreXattr(url, name, previous):
            let path = FS.path(url)
            currentName = FS.name(path)
            _ = try await attempt(path) {
                if let previous {
                    try ExtendedAttributes.write(name, previous, at: path)
                } else {
                    try ExtendedAttributes.remove(name, at: path)
                }
            }
            finishItem(bytes: 0)
        case let .recreateFolder(url, attributes):
            let path = FS.path(url)
            currentName = FS.name(path)
            _ = try await attempt(path) {
                guard let info = FS.info(path) else {
                    try FS.makeDirectory(path)
                    rebuilt.append(path)
                    recreated.append((path, attributes))
                    return
                }
                guard FS.isDirectory(info) else { throw FS.Failure.posix(EEXIST) }
            }
            finishItem(bytes: 0)
        }
    }

    /// Moves the item at `url` to `original`, where there must be nothing.
    private func putBack(_ url: URL, at original: URL) async throws {
        let source = FS.path(url)
        let target = FS.path(original)
        let free: Void? = try await attempt(source) {
            _ = try FS.existingInfo(source)
            if FS.info(target) != nil {
                throw FS.Failure("\u{201C}\(FS.name(target))\u{201D} already exists where this item was.")
            }
        }
        guard free != nil else { return }
        if FS.info(source)?.st_dev != FS.folderInfo(FS.parent(target))?.st_dev { rebuilt.append(target) }
        let stepMark = steps.count
        let createdMark = created.count
        let moved = try await place(
            source, into: FS.parent(target), as: FS.name(target), mode: .move, records: false
        )
        // A folder copied across volumes records its items; none of that is wanted here.
        steps.removeSubrange(stepMark...)
        created.removeSubrange(createdMark...)
        if moved {
            created.append(original)
        } else if errors.isEmpty {
            errors.append(OperationError(url: url, message: "The item could not be moved back completely."))
        }
    }

    // MARK: - Cancellation, errors, progress

    private func checkCancelled() throws {
        if flag.isSet { throw CancellationError() }
    }

    /// Runs `body`, asking what to do while it fails. Nil if the item was skipped.
    private func attempt<T>(_ path: String, _ body: () throws -> T) async throws -> T? {
        while true {
            try checkCancelled()
            do {
                return try body()
            } catch is CancellationError {
                throw CancellationError()
            } catch let collision as Collision {
                // Not a failure: the conflict question is to be asked.
                throw collision
            } catch {
                let failed = (error as? FS.Failure)?.path ?? path
                let failure = OperationError(
                    url: FS.url(failed, isDirectory: FS.info(failed).map(FS.isDirectory) ?? false),
                    message: error.localizedDescription
                )
                if skipAllErrors {
                    errors.append(failure)
                    return nil
                }
                let (choice, applyToAll) = await errorResolver(failure)
                switch choice {
                case .retry:
                    continue
                case .skip:
                    skipAllErrors = applyToAll
                    errors.append(failure)
                    return nil
                case .cancel:
                    errors.append(failure)
                    flag.set()
                    throw CancellationError()
                }
            }
        }
    }

    private func report(current bytes: Int64 = 0, force: Bool = false) {
        let now = ContinuousClock.now
        if !force, let lastReport, now - lastReport < .milliseconds(50) { return }
        lastReport = now
        reportedBytes = max(reportedBytes, min(doneBytes + bytes, totalBytes))

        let elapsed = (now - start) / .seconds(1)
        let fraction = totalBytes > 0
            ? Double(reportedBytes) / Double(totalBytes)
            : totalItems > 0 ? Double(doneItems) / Double(totalItems) : 0
        let eta = fraction > 0 && elapsed > 0.5 ? elapsed * (1 - min(fraction, 1)) / fraction : nil
        progress.yield(OperationProgress(
            completedBytes: reportedBytes, totalBytes: totalBytes,
            completedItems: min(doneItems, totalItems), totalItems: totalItems,
            currentName: currentName, eta: isIndeterminate ? nil : eta,
            isIndeterminate: isIndeterminate && doneItems < totalItems
        ))
    }

    private func finishItem(bytes: Int64) {
        doneItems += 1
        doneBytes += bytes
        report(force: doneItems == totalItems)
    }

    /// Items and bytes below `path`, counted as the transfer counts them.
    private func measure(_ path: String) throws -> (items: Int, bytes: Int64) {
        try checkCancelled()
        guard let info = FS.info(path) else { return (1, 0) }
        guard FS.isDirectory(info) else {
            return (1, info.st_mode & S_IFMT == S_IFREG ? Int64(info.st_size) : 0)
        }
        if FS.isPackage(path) { return (1, try packageSize(path)) }
        var items = 0
        var bytes: Int64 = 0
        for name in (try? FS.children(path)) ?? [] {
            let child = try measure(FS.join(path, name))
            items += child.items
            bytes += child.bytes
        }
        return (items, bytes)
    }

    private func packageSize(_ path: String) throws -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: FS.url(path, isDirectory: true), includingPropertiesForKeys: keys, options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }
        var bytes: Int64 = 0
        while let entry = enumerator.nextObject() as? URL {
            try checkCancelled()
            let values = try? entry.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true { bytes += Int64(values?.fileSize ?? 0) }
        }
        return bytes
    }

    // MARK: - Copy and move

    private func transfer(_ sources: [URL], to folder: URL, mode: Mode) async throws {
        let destination = FS.path(folder)
        guard let destinationInfo = try await attempt(destination, { try directoryInfo(destination) }) else { return }

        // Everything that can be refused is, before anything moves.
        var accepted: [(url: URL, path: String, isThere: Bool)] = []
        for url in sources {
            let path = FS.path(url)
            guard let isThere = try await attempt(path, { () -> Bool in
                let info = try FS.existingInfo(path)
                if FS.isDirectory(info), FS.contains(info, path: destination) {
                    throw FS.Failure("A folder cannot be put inside itself.")
                }
                // Through a link, the folder the item is in may be the destination itself.
                let isThere = FS.folderInfo(FS.parent(path)).map { FS.isSame($0, destinationInfo) } ?? false
                // Moving a protected folder away file by file would empty it.
                if mode == .move, !isThere { try refuseProtected(path, info) }
                return isThere
            }) else { continue }
            accepted.append((url, path, isThere))
        }

        for (_, path, _) in accepted {
            // A move within a volume is a rename, however much is in the item.
            if mode == .move, FS.info(path)?.st_dev == destinationInfo.st_dev {
                totalItems += 1
            } else {
                let size = try measure(path)
                totalItems += size.items
                totalBytes += size.bytes
            }
        }

        for (url, path, isThere) in accepted {
            var name = FS.name(path)
            if isThere {
                if mode == .move {
                    finishItem(bytes: 0)
                    continue
                }
                name = uniqueName(for: path, in: destination, style: .copySuffix)
            }
            try await item(url) {
                try await place(path, into: destination, as: name, mode: mode, records: true)
            }
        }
    }

    private func directoryInfo(_ path: String) throws -> stat {
        var info = stat()
        guard stat(path, &info) == 0 else { throw FS.Failure.posix() }
        guard FS.isDirectory(info) else { throw FS.Failure.posix(ENOTDIR) }
        return info
    }

    private func uniqueName(for source: String, in folder: String, style: UniqueName.Style) -> String {
        uniqueName(
            FS.name(source), in: folder, style: style,
            isDirectory: FS.info(source).map(FS.isDirectory) == true && !FS.isPackage(source)
        )
    }

    private func uniqueName(_ name: String, in folder: String, style: UniqueName.Style, isDirectory: Bool) -> String {
        UniqueName.next(
            for: name, in: FS.url(folder, isDirectory: true), style: style,
            caseInsensitive: !FS.isCaseSensitive(folder),
            existing: Set((try? FS.children(folder)) ?? []), isDirectory: isDirectory
        )
    }

    /// Puts `source` into `folder` under `name`, merging folders and asking about other collisions.
    /// `records` is false inside a folder whose own undo step covers its contents.
    /// False if `source` or something in it was left behind.
    private func place(
        _ source: String, into folder: String, as name: String, mode: Mode, records: Bool
    ) async throws -> Bool {
        while true {
            do {
                return try await placeOnce(source, into: folder, as: name, mode: mode, records: records)
            } catch is Collision {
                // Look again at what is there now, and ask about it.
            }
        }
    }

    private func placeOnce(
        _ source: String, into folder: String, as name: String, mode: Mode, records: Bool
    ) async throws -> Bool {
        try checkCancelled()
        currentName = FS.name(source)
        report()
        guard let info = try await attempt(source, { try FS.existingInfo(source) }) else { return false }
        let isFolder = FS.isDirectory(info) && !FS.isPackage(source)
        var target = FS.join(folder, name)
        var replace = false

        if let existing = FS.info(target) {
            // Replacing or merging into a folder that holds the source would take the source with it.
            let holdsSource = FS.isDirectory(existing) && FS.contains(existing, path: FS.parent(source))
            if FS.isSame(existing, info) || holdsSource {
                _ = try await attempt(source) {
                    throw FS.Failure("The source and the destination overlap.")
                }
                return false
            }
            if isFolder, FS.isDirectory(existing), !FS.isPackage(target) {
                return try await mergeFolder(source, into: target, mode: mode, records: records)
            }
            switch try await choice(source: source, existing: target) {
            case .skip:
                let size = mode == .move && info.st_dev == FS.info(folder)?.st_dev ? 0 : try measure(source).bytes
                finishItem(bytes: size)
                return false
            case .keepBoth:
                target = FS.join(folder, uniqueName(
                    FS.name(target), in: folder, style: .keepBoth, isDirectory: isFolder
                ))
            case .replace:
                replace = true
            }
        }

        if mode == .move {
            switch try await attempt(source, { try renameIntoPlace(source, to: target, replacing: replace, records: records) }) {
            case nil: return false
            case true?:
                finishItem(bytes: 0)
                hooks.didTransferItem?(FS.url(source, isDirectory: isFolder), flag.set)
                return true
            case false?: break // another volume
            }
        }
        if isFolder {
            return try await transferFolder(source, to: target, mode: mode, replacing: replace, records: records)
        }
        return try await transferLeaf(source, to: target, mode: mode, replacing: replace, records: records)
    }

    private func choice(source: String, existing: String) async throws -> ConflictChoice {
        // Replacing a folder with a file, or a file with a folder, is never agreed to in advance.
        func isFolder(_ path: String) -> Bool { FS.info(path).map(FS.isDirectory) == true && !FS.isPackage(path) }
        let crossesKinds = isFolder(source) != isFolder(existing)
        if let stickyChoice, !(crossesKinds && stickyChoice == .replace) { return stickyChoice }
        let (choice, applyToAll) = await conflicts(ConflictRequest(
            source: FS.url(source, isDirectory: FS.info(source).map(FS.isDirectory) ?? false),
            existing: FS.url(existing, isDirectory: FS.info(existing).map(FS.isDirectory) ?? false),
            index: doneItems, remaining: max(totalItems - doneItems - 1, 0)
        ))
        try checkCancelled()
        if applyToAll, !(crossesKinds && choice == .replace) { stickyChoice = choice }
        return choice
    }

    /// Moves a move within a volume. False, having done nothing, if it has to be copied instead.
    private func renameIntoPlace(_ source: String, to target: String, replacing: Bool, records: Bool) throws -> Bool {
        let info = try FS.existingInfo(source)
        guard info.st_dev == (try directoryInfo(FS.parent(target))).st_dev else { return false }
        // Checked first, so that nothing is trashed for a rename that cannot happen.
        if info.st_flags & FS.lockFlags != 0 { throw FS.Failure.posix(EPERM) }
        let isDirectory = FS.isDirectory(info)
        do {
            try committing(to: target, replacing: replacing) {
                hooks.willCommit?(target)
                let code = hooks.renameIntoPlace?(source, target) ?? FS.renameExclusively(source, to: target)
                // Thrown, so that what was to be replaced is put back before copying starts.
                if code == EXDEV { throw CrossesVolumes() }
                if code == EEXIST { throw Collision() }
                if code != 0 { throw FS.Failure.posix(code) }
            }
        } catch is CrossesVolumes {
            return false
        }
        let url = FS.url(target, isDirectory: isDirectory)
        if records {
            steps.append(RecordedStep(.moveBack(from: url, to: FS.url(source, isDirectory: isDirectory))))
            created.append(url)
        }
        return true
    }

    /// Runs `commit`, which puts something at `target`, after trashing what is there if `replacing`.
    /// If `commit` fails, the trashed item is put back.
    private func committing(to target: String, replacing: Bool, _ commit: () throws -> Void) throws {
        var trashed: (from: String, to: URL)?
        if replacing, FS.info(target) != nil {
            trashed = (target, try moveToTrash(target))
        }
        do {
            try commit()
        } catch {
            if let trashed, FS.renameExclusively(FS.path(trashed.to), to: trashed.from) == 0 {
                steps.removeLast()
            }
            throw error
        }
    }

    /// Trashes the item and records how to get it back.
    @discardableResult
    private func moveToTrash(_ path: String) throws -> URL {
        let info = try FS.existingInfo(path)
        let url = FS.url(path, isDirectory: FS.isDirectory(info))
        let trashed = try renameToTrash(url, path, info)
        steps.append(RecordedStep(.restoreFromTrash(trashURL: trashed, original: url)))
        return trashed
    }

    /// The only way to the Trash. `trashItem` copies what it cannot rename, and may then remove
    /// the originals, so it is only called when a rename will do.
    private func renameToTrash(_ url: URL, _ path: String, _ info: stat) throws -> URL {
        try refuseProtected(path, info)
        let name = FS.name(path)
        // The code is what `removeEmptied` looks for on a volume without a Trash.
        let noTrash = CocoaError(.featureUnsupported, userInfo: [
            NSLocalizedDescriptionKey: "\u{201C}\(name)\u{201D} can\u{2019}t be moved to the Trash from this volume.",
        ])
        if hooks.hasNoTrash { throw noTrash }
        let folder = try? FileManager.default.url(
            for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: true
        )
        guard let folder, FS.info(FS.path(folder))?.st_dev == info.st_dev else { throw noTrash }
        guard access(FS.parent(path), W_OK) == 0 else {
            throw FS.Failure("You don\u{2019}t have permission to move \u{201C}\(name)\u{201D} to the Trash.")
        }
        let trashed: URL
        if let trashItem = hooks.trashItem {
            trashed = try trashItem(url)
        } else {
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            guard let result = result as URL? else { throw FS.Failure("The Trash did not report where the item went.") }
            trashed = result
        }
        // Were it copied after all, what is in the Trash is not to be taken for the item.
        guard FS.info(path) == nil, FS.info(FS.path(trashed))?.st_dev == info.st_dev else {
            throw FS.Failure("\u{201C}\(name)\u{201D} could not be moved to the Trash.")
        }
        return trashed
    }

    /// Transfers a folder onto an existing one, item by item.
    private func mergeFolder(_ source: String, into target: String, mode: Mode, records: Bool) async throws -> Bool {
        guard let names = try await attempt(source, { try childrenOnOneVolume(source) }) else { return false }
        // A move within a volume counts the folder as one item until it has to be merged.
        if mode == .move, FS.info(source)?.st_dev == FS.info(target)?.st_dev {
            totalItems += names.count - 1
        }
        // Read before the folder is emptied, in case it has to be made again.
        let attributes = mode == .move ? FolderAttributes(reading: source) : FolderAttributes()
        var complete = true
        for name in names {
            // Finder's own bookkeeping is not worth a question.
            if name == ".DS_Store", FS.info(FS.join(target, name)) != nil {
                finishItem(bytes: 0)
                continue
            }
            if try await !place(FS.join(source, name), into: target, as: name, mode: mode, records: true) {
                complete = false
            }
        }
        if mode == .move, complete {
            guard try await attempt(source, { try removeEmptied(source, attributes) }) != nil else { return false }
        }
        return complete
    }

    /// Puts a folder a merge has emptied in the Trash, so that undo gets that very folder back.
    /// Anything that turned up in it keeps it where it is. Without a Trash it is removed with
    /// `rmdir`, and its attributes are recorded to make it again.
    private func removeEmptied(_ folder: String, _ attributes: FolderAttributes) throws {
        let names = try FS.children(folder)
        // A `.DS_Store` that was left behind goes with the folder.
        guard names.allSatisfy({ $0 == ".DS_Store" }) else { throw FS.Failure.posix(ENOTEMPTY) }
        do {
            try moveToTrash(folder)
        } catch let error as CocoaError where error.code == .featureUnsupported && names.isEmpty {
            try FS.removeEmptyDirectory(folder)
            steps.append(RecordedStep(.recreateFolder(FS.url(folder, isDirectory: true), attributes)))
        }
    }

    /// Lists a folder, refusing one that is another volume's mount point: moving or deleting
    /// what is in it would empty that volume.
    private func childrenOnOneVolume(_ folder: String) throws -> [String] {
        let info = try FS.existingInfo(folder)
        if let parent = FS.folderInfo(FS.parent(folder)), parent.st_dev != info.st_dev {
            throw FS.Failure("This folder is a mounted volume.")
        }
        return try FS.children(folder)
    }

    /// Transfers a folder to where there is none, or in place of a file: file by file, so that an
    /// interrupted move leaves each file in exactly one of the two places.
    private func transferFolder(
        _ source: String, to target: String, mode: Mode, replacing: Bool, records: Bool
    ) async throws -> Bool {
        var names: [String] = []
        let mark = steps.count
        let made: Void? = try await attempt(source) {
            // Moving out of a mounted volume's root would empty the volume.
            names = mode == .move ? try childrenOnOneVolume(source) : try FS.children(source)
            try committing(to: target, replacing: replacing) {
                hooks.willCommit?(target)
                if mkdir(target, 0o777) != 0 {
                    if errno == EEXIST { throw Collision() }
                    throw FS.Failure.posix()
                }
            }
        }
        guard made != nil else { return false }

        let url = FS.url(target, isDirectory: true)
        let folderStep = steps.count
        if records {
            steps.append(RecordedStep(.trashCreated(url)))
            created.append(url)
        }
        let replaced = folderStep > mark
        let partialBefore = partialRemovals
        do {
            let complete = try await fillFolder(source, names: names, into: target, mode: mode)
            // The copy's own step covers everything in it.
            if mode == .copy, records { steps.removeSubrange((folderStep + 1)...) }
            if records, mode == .move, partialRemovals > partialBefore {
                // Trashing the folder would take the only whole copy of what is in it.
                steps.remove(at: folderStep)
            } else if mode == .move, complete {
                let url = FS.url(source, isDirectory: true)
                guard try await attempt(source, { try FS.removeEmptyDirectory(source) }) != nil else { return false }
                if records {
                    // Moved whole: one step stands for it, after any that trashed what it replaced.
                    steps.removeSubrange(folderStep...)
                    steps.append(RecordedStep(.moveBack(from: FS.url(target, isDirectory: true), to: url)))
                }
            }
            return complete
        } catch {
            // Interrupted. A half copy is of no use; a half move holds what is no longer in the source.
            if mode == .copy, records, trashPartialCopy(target) {
                steps.removeSubrange(folderStep...)
                created.removeAll { $0 == url }
                if replaced, case let .restoreFromTrash(trashURL, _) = steps.last?.step,
                   FS.renameExclusively(FS.path(trashURL), to: target) == 0 {
                    steps.removeLast()
                }
            } else {
                // What did arrive still gets the folder's attributes.
                try? FS.copyAttributes(from: source, to: target)
                if mode == .copy, records { steps.removeSubrange((folderStep + 1)...) }
                if records, mode == .move, partialRemovals > partialBefore { steps.remove(at: folderStep) }
            }
            throw error
        }
    }

    /// False if the Trash would not take it, in which case it stays where it is.
    private func trashPartialCopy(_ path: String) -> Bool {
        guard let info = FS.info(path),
              let trashed = try? renameToTrash(FS.url(path, isDirectory: true), path, info) else { return false }
        hooks.didTrashPartialCopy?(trashed)
        return true
    }

    /// Transfers the contents of `source` into the folder just made at `target`, then its attributes.
    /// False if something was left behind.
    private func fillFolder(_ source: String, names: [String], into target: String, mode: Mode) async throws -> Bool {
        var complete = true
        for name in names {
            let child = FS.join(source, name)
            if let info = FS.info(child), FS.isDirectory(info), info.st_dev != FS.info(source)?.st_dev {
                _ = try await attempt(child) { throw FS.Failure("This folder is a mounted volume.") }
                complete = false
                continue
            }
            if try await !place(child, into: target, as: name, mode: mode, records: mode == .move) {
                complete = false
            }
        }

        let attributed: Void? = try await attempt(source) { try FS.copyAttributes(from: source, to: target) }
        return complete && attributed != nil
    }

    /// Transfers a file, symlink or package as one unit.
    private func transferLeaf(
        _ source: String, to target: String, mode: Mode, replacing: Bool, records: Bool
    ) async throws -> Bool {
        var bytes: Int64 = 0
        var leftBehind: String?
        let done: Void? = try await attempt(source) {
            let before = try FS.existingInfo(source)
            let isDirectory = FS.isDirectory(before)
            bytes = isDirectory ? try packageSize(source)
                : before.st_mode & S_IFMT == S_IFREG ? Int64(before.st_size) : 0
            // A source that could not be removed in full is refused while it is still whole.
            let snapshot = mode == .move ? try removableSnapshot(source) : [:]

            let folder = FS.parent(target)
            let staged = FS.join(folder, ".macexplorer-\(UUID().uuidString).partial")
            defer { FS.discard(staged) }
            var copied: Int64 = 0
            try copyTree(source, to: staged, canClone: before.st_dev == (try directoryInfo(folder)).st_dev, copied: &copied)
            if mode == .move {
                hooks.didCopyForMove?(FS.url(source, isDirectory: isDirectory))
                guard try removableSnapshot(source) == snapshot else {
                    throw FS.Failure("The item changed while it was being copied.")
                }
                try verify(staged, matches: source)
            }

            let mark = steps.count
            try committing(to: target, replacing: replacing) {
                hooks.willCommit?(target)
                try commit(staged, to: target, asksAgain: true)
            }
            if mode == .move {
                do {
                    if isDirectory {
                        hooks.willRemovePackage?(FS.url(source, isDirectory: true))
                        try removeTree(source, listedIn: target)
                    } else {
                        try FS.unlinkItem(source)
                    }
                } catch where !isDirectory && FS.info(source) != nil {
                    // The source is whole, so the copy is taken back.
                    FS.discard(target)
                    if steps.count > mark, case let .restoreFromTrash(trashURL, _) = steps[steps.count - 1].step,
                       FS.renameExclusively(FS.path(trashURL), to: target) == 0 {
                        steps.removeLast()
                    }
                    throw error
                } catch {
                    // Partly removed: the copy is the only whole one and stays.
                    leftBehind = error.localizedDescription
                    partialRemovals += 1
                }
            }

            let url = FS.url(target, isDirectory: isDirectory)
            if records {
                // A copy left next to a partly removed source gets no step: it must not be trashed.
                if mode == .copy {
                    steps.append(RecordedStep(.trashCreated(url)))
                } else if leftBehind == nil {
                    steps.append(RecordedStep(.moveBack(from: url, to: FS.url(source, isDirectory: isDirectory))))
                }
                created.append(url)
            }
        }
        guard done != nil else { return false }
        finishItem(bytes: bytes)
        if let leftBehind {
            errors.append(OperationError(
                url: FS.url(source, isDirectory: true),
                message: "Copied, but the original could not be removed completely: \(leftBehind)"
            ))
        }
        hooks.didTransferItem?(FS.url(source, isDirectory: false), flag.set)
        return leftBehind == nil
    }

    /// Renames a finished copy to its real name.
    private func commit(_ staged: String, to target: String, asksAgain: Bool = false) throws {
        let flags = try FS.existingInfo(staged).st_flags
        // A locked item cannot be renamed, so the lock goes on afterwards.
        if flags & FS.lockFlags != 0 { lchflags(staged, flags & ~FS.lockFlags) }
        let code = FS.renameExclusively(staged, to: target)
        if code == EEXIST, asksAgain { throw Collision() }
        guard code == 0 else { throw FS.Failure.posix(code) }
        if flags & FS.lockFlags != 0 { lchflags(target, flags) }
    }

    /// Copies a file, symlink or whole directory to a path where there is nothing.
    private func copyTree(_ source: String, to target: String, canClone: Bool, copied: inout Int64) throws {
        try checkCancelled()
        let info = try FS.existingInfo(source)
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            try FS.makeDirectory(target)
            for name in try FS.children(source) {
                let child = FS.join(source, name)
                if let childInfo = FS.info(child), childInfo.st_dev != info.st_dev {
                    throw FS.Failure("\(name) is a mounted volume.")
                }
                try copyTree(child, to: FS.join(target, name), canClone: canClone, copied: &copied)
            }
            try FS.copyAttributes(from: source, to: target)
        case S_IFREG, S_IFLNK:
            try copyFile(source, to: target, canClone: canClone, before: copied)
            if info.st_mode & S_IFMT == S_IFREG { copied += Int64(info.st_size) }
        default:
            throw FS.Failure("This kind of item cannot be copied.")
        }
    }

    private final class CopyContext {
        let engine: FileOperationEngine
        let before: Int64
        init(engine: FileOperationEngine, before: Int64) {
            self.engine = engine
            self.before = before
        }
    }

    private func copyFile(_ source: String, to target: String, canClone: Bool, before: Int64) throws {
        var flags = COPYFILE_ALL | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL
        if canClone, allowClone { flags |= COPYFILE_CLONE }

        guard let state = copyfile_state_alloc() else { throw FS.Failure.posix() }
        defer { copyfile_state_free(state) }
        let context = CopyContext(engine: self, before: before)
        let callback: copyfile_callback_t = { what, stage, state, _, _, context in
            guard let context else { return COPYFILE_CONTINUE }
            let copy = Unmanaged<CopyContext>.fromOpaque(context).takeUnretainedValue()
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                var bytes: off_t = 0
                copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &bytes)
                copy.engine.report(current: copy.before + Int64(bytes))
                copy.engine.hooks.didCopyChunk?(Int64(bytes), copy.engine.flag.set)
            }
            return copy.engine.flag.isSet ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(context).toOpaque())

        let (status, code) = withExtendedLifetime(context) {
            let status = copyfile(source, target, state, copyfile_flags_t(flags))
            return (status, errno)
        }
        try checkCancelled()
        // A clone returns a positive value.
        guard status >= 0 else { throw FS.Failure.posix(code) }
    }

    private struct Snapshot: Equatable {
        var type: mode_t
        var size: off_t = 0
        var seconds = 0
        var nanoseconds = 0
    }

    private static let undeletable = FS.lockFlags | UInt32(SF_IMMUTABLE) | UInt32(SF_APPEND) | UInt32(SF_NOUNLINK)

    /// Every item of the tree at `path`, by relative path. Fails if any of it could not be removed:
    /// it is locked, or its folder cannot be written.
    private func removableSnapshot(_ path: String) throws -> [String: Snapshot] {
        var entries: [String: Snapshot] = [:]
        func requireWritable(_ folder: String) throws {
            guard access(folder, W_OK | X_OK) == 0 else { throw FS.Failure.posix() }
        }
        func add(_ path: String, as relative: String) throws {
            try checkCancelled()
            let info = try FS.existingInfo(path)
            if info.st_flags & Self.undeletable != 0 {
                throw FS.Failure("\u{201C}\(FS.name(path))\u{201D} is locked.")
            }
            var entry = Snapshot(type: info.st_mode & S_IFMT)
            if FS.isDirectory(info) {
                let names = try FS.children(path)
                if !names.isEmpty { try requireWritable(path) }
                for name in names { try add(FS.join(path, name), as: relative + "/" + name) }
            } else {
                entry.size = info.st_size
                entry.seconds = info.st_mtimespec.tv_sec
                entry.nanoseconds = info.st_mtimespec.tv_nsec
            }
            entries[relative] = entry
        }
        try requireWritable(FS.parent(path))
        try add(path, as: "")
        return entries
    }

    /// Checks that a copy has every item of the source, files with the same size and date.
    private func verify(_ copy: String, matches source: String) throws {
        let original = try FS.existingInfo(source)
        let info = try FS.existingInfo(copy)
        guard original.st_mode & S_IFMT == info.st_mode & S_IFMT else {
            throw FS.Failure("The copy does not match the original.")
        }
        if FS.isDirectory(original) {
            let names = try FS.children(source)
            guard try FS.children(copy).count == names.count else {
                throw FS.Failure("The copy is missing items.")
            }
            for name in names { try verify(FS.join(copy, name), matches: FS.join(source, name)) }
        } else if original.st_size != info.st_size {
            throw FS.Failure("The size of the copy does not match the original.")
        } else if original.st_mode & S_IFMT == S_IFREG,
                  abs(original.st_mtimespec.tv_sec - info.st_mtimespec.tv_sec) > 2 {
            // Some file systems keep coarser dates.
            throw FS.Failure("The date of the copy does not match the original.")
        }
    }

    /// Removes what the verified `copy` also has, so that anything added to the original since
    /// then is kept (and makes this fail). Stops at the first item that refuses.
    private func removeTree(_ path: String, listedIn copy: String) throws {
        let info = try FS.existingInfo(path)
        guard FS.isDirectory(info) else { return try FS.unlinkItem(path) }
        if let parent = FS.folderInfo(FS.parent(path)), parent.st_dev != info.st_dev {
            throw FS.Failure("This folder is a mounted volume.")
        }
        for name in try FS.children(copy) where FS.info(FS.join(path, name)) != nil {
            try removeTree(FS.join(path, name), listedIn: FS.join(copy, name))
        }
        try FS.removeEmptyDirectory(path)
    }

    // MARK: - Trash and delete

    private func refuseProtected(_ path: String, _ info: stat) throws {
        if let objection = protection.objection(to: path, info) {
            throw FS.Failure("\u{201C}\(FS.name(path))\u{201D} \(objection).")
        }
    }

    private func trash(_ items: [URL]) async throws {
        totalItems = items.count
        for url in items {
            let path = FS.path(url)
            currentName = FS.name(path)
            report()
            try await item(url) { try await attempt(path, { try moveToTrash(path) }) != nil }
            finishItem(bytes: 0)
        }
    }

    private func delete(_ items: [URL]) async throws {
        totalItems = items.count
        for path in items.map(FS.path) {
            currentName = FS.name(path)
            report()
            _ = try await deletePermanently(path)
            finishItem(bytes: 0)
        }
    }

    /// False if something was left.
    private func deletePermanently(_ path: String) async throws -> Bool {
        try checkCancelled()
        guard let info = try await attempt(path, {
            let info = try FS.existingInfo(path)
            try refuseProtected(path, info)
            return info
        }) else { return false }
        guard FS.isDirectory(info) else {
            return try await attempt(path, { try FS.unlinkItem(path) }) != nil
        }
        guard let names = try await attempt(path, { try childrenOnOneVolume(path) }) else { return false }
        var complete = true
        for name in names {
            if try await !deletePermanently(FS.join(path, name)) { complete = false }
        }
        guard complete else { return false }
        return try await attempt(path, { try FS.removeEmptyDirectory(path) }) != nil
    }

    // MARK: - New items, rename, duplicate, merge

    private func createFolder(in folder: URL, name: String?) async throws {
        totalItems = 1
        let parent = FS.path(folder)
        _ = try await attempt(parent) {
            let requested = name ?? "New folder"
            try validate(requested)
            let path = FS.join(parent, uniqueName(requested, in: parent, style: .newItem, isDirectory: true))
            try FS.makeDirectory(path)
            record(FS.url(path, isDirectory: true))
        }
        finishItem(bytes: 0)
    }

    private func createFile(in folder: URL, name: String?, template: URL?) async throws {
        totalItems = 1
        let parent = FS.path(folder)
        // A template that is a symlink stands for its target.
        let source = template.map { FS.path($0.resolvingSymlinksInPath()) }
        let requested = name ?? template?.lastPathComponent ?? "New Text Document.txt"
        _ = try await attempt(source ?? parent) {
            try validate(requested)
            let isDirectory = source.flatMap(FS.info).map(FS.isDirectory) ?? false
            let path = FS.join(parent, uniqueName(requested, in: parent, style: .newItem, isDirectory: false))
            if let source {
                let staged = FS.join(parent, ".macexplorer-\(UUID().uuidString).partial")
                defer { FS.discard(staged) }
                var copied: Int64 = 0
                let sameVolume = try FS.existingInfo(source).st_dev == directoryInfo(parent).st_dev
                try copyTree(source, to: staged, canClone: sameVolume, copied: &copied)
                try commit(staged, to: path)
            } else {
                let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o666)
                guard descriptor >= 0 else { throw FS.Failure.posix() }
                close(descriptor)
            }
            record(FS.url(path, isDirectory: isDirectory))
        }
        finishItem(bytes: 0)
    }

    private func record(_ url: URL) {
        created.append(url)
        steps.append(RecordedStep(.trashCreated(url)))
    }

    private func validate(_ name: String) throws {
        if name.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains("\0") {
            throw FS.Failure("\u{201C}\(name)\u{201D} is not a valid name.")
        }
    }

    private func setTags(_ changes: [TagChange]) async throws {
        totalItems = changes.count
        for change in changes {
            try checkCancelled()
            let path = FS.path(change.url)
            currentName = FS.name(path)
            try await item(change.url) {
                let before = TagStore.snapshot(path)
                let written: Void? = try await attempt(path) {
                    do {
                        try TagStore.write(change.tags, to: path)
                    } catch {
                        // Half a write is put back, as far as the item lets it.
                        try? TagStore.restore(before, to: path)
                        throw error
                    }
                }
                guard written != nil else { return false }
                steps.append(RecordedStep(.restoreTags(change.url, before)))
                return true
            }
            finishItem(bytes: 0)
        }
    }

    private func setXattr(_ url: URL, name: String, value: Data) async throws {
        totalItems = 1
        let path = FS.path(url)
        currentName = FS.name(path)
        try await item(url) {
            // Nothing is written unless the old value is known: undo would take it to be absent.
            // The outer nil is a skip, the inner one an absent attribute.
            guard let before = try await attempt(path, { try ExtendedAttributes.value(name, of: url) })
            else { return false }
            let written: Void? = try await attempt(path) {
                do {
                    try ExtendedAttributes.write(name, value, at: path)
                } catch {
                    // Put the old value back, as far as the item lets it.
                    restorePrevious(before, name: name, at: path)
                    throw error
                }
            }
            guard written != nil else { return false }
            steps.append(RecordedStep(.restoreXattr(url, name: name, previous: before)))
            return true
        }
        finishItem(bytes: 0)
    }

    private func removeXattr(_ url: URL, name: String) async throws {
        totalItems = 1
        let path = FS.path(url)
        currentName = FS.name(path)
        try await item(url) {
            // Nothing is written unless the old value is known: undo would take it to be absent.
            // The outer nil is a skip, the inner one an absent attribute.
            guard let before = try await attempt(path, { try ExtendedAttributes.value(name, of: url) })
            else { return false }
            let written: Void? = try await attempt(path) {
                do {
                    try ExtendedAttributes.remove(name, at: path)
                } catch {
                    restorePrevious(before, name: name, at: path)
                    throw error
                }
            }
            guard written != nil else { return false }
            steps.append(RecordedStep(.restoreXattr(url, name: name, previous: before)))
            return true
        }
        finishItem(bytes: 0)
    }

    /// Puts the recorded old value back after a half-done write.
    private func restorePrevious(_ previous: Data?, name: String, at path: String) {
        if let previous {
            try? ExtendedAttributes.write(name, previous, at: path)
        } else {
            try? ExtendedAttributes.remove(name, at: path)
        }
    }

    private func rename(_ item: URL, to newName: String) async throws {
        totalItems = 1
        let source = FS.path(item)
        currentName = FS.name(source)
        _ = try await attempt(source) { try renameItem(source, to: newName) }
        finishItem(bytes: 0)
    }

    private func renameItem(_ source: String, to newName: String) throws {
        try validate(newName)
        let info = try FS.existingInfo(source)
        let oldName = FS.name(source)
        guard !newName.utf8.elementsEqual(oldName.utf8) else { return }
        let target = FS.join(FS.parent(source), newName)
        if let existing = FS.info(target), FS.isSame(existing, info), newName.lowercased() == oldName.lowercased() {
            // Only the case changes: the "existing" item is this one.
            guard Darwin.rename(source, target) == 0 else { throw FS.Failure.posix() }
        } else {
            let code = FS.renameExclusively(source, to: target)
            // "File exists" alone does not say what to do about it.
            if code == EEXIST { throw FS.Failure("An item named \u{201C}\(newName)\u{201D} already exists.") }
            guard code == 0 else { throw FS.Failure.posix(code) }
        }
        let url = FS.url(target, isDirectory: FS.isDirectory(info))
        created.append(url)
        steps.append(RecordedStep(.renameBack(from: url, to: FS.url(source, isDirectory: FS.isDirectory(info)))))
    }

    /// Renames all the items or none. `batchRename` counts its own progress unless it is the
    /// revert of a record, which has counted it already.
    private func batchRename(_ renames: [(path: String, name: String)]) async throws {
        let changes = renames.filter { !$0.name.utf8.elementsEqual(FS.name($0.path).utf8) }
        if totalItems == 0 { totalItems = changes.count }
        guard let first = changes.first else { return }
        _ = try await attempt(first.path) { try renameTogether(changes) }
        for change in changes {
            currentName = change.name
            finishItem(bytes: 0)
        }
    }

    /// One try at renaming them all. A failure or a cancel puts back what was renamed before it
    /// is thrown; an item that cannot be put back is recorded as it now is, and reported here.
    private func renameTogether(_ changes: [(path: String, name: String)]) throws {
        var isDirectory: [Bool] = []
        for change in changes {
            do {
                try validate(change.name)
                isDirectory.append(FS.isDirectory(try FS.existingInfo(change.path)))
            } catch {
                throw FS.Failure(error.localizedDescription, path: change.path)
            }
        }
        let targets = changes.map { FS.join(FS.parent($0.path), $0.name) }
        let caseSensitive = FS.isCaseSensitive(FS.parent(changes[0].path))
        func key(_ path: String) -> String { caseSensitive ? path : path.lowercased() }

        // Everything that can be refused is, before the first rename. `blocker` is the item that
        // has to move for another to get its target; `waiting` is the same the other way round.
        var sources: [String: Int] = [:]
        for (item, change) in changes.enumerated() {
            guard sources.updateValue(item, forKey: key(change.path)) == nil else {
                throw FS.Failure("The item is listed twice.", path: change.path)
            }
        }
        var taken: Set<String> = []
        var blocker = [Int?](repeating: nil, count: changes.count)
        var waiting = blocker
        for (item, target) in targets.enumerated() {
            let owner = sources[key(target)]
            guard taken.insert(key(target)).inserted, owner != nil || FS.info(target) == nil else {
                throw FS.Failure(
                    "\u{201C}\(changes[item].name)\u{201D} already exists.", path: changes[item].path
                )
            }
            if let owner, owner != item {
                blocker[item] = owner
                waiting[owner] = item
            }
        }

        /// Never overwrites. A change of case only finds the item itself at its target.
        func renameOne(_ source: String, to target: String) -> Int32 {
            if key(source) == key(target), let from = FS.info(source), let to = FS.info(target), FS.isSame(from, to) {
                return Darwin.rename(source, target) == 0 ? 0 : errno
            }
            return FS.renameExclusively(source, to: target)
        }
        var current = changes.map(\.path)
        var moves: [(item: Int, from: String, to: String)] = []
        func move(_ item: Int, to target: String) throws {
            try checkCancelled()
            let code = renameOne(current[item], to: target)
            guard code == 0 else {
                throw FS.Failure(String(cString: strerror(code)), path: changes[item].path)
            }
            moves.append((item, current[item], target))
            current[item] = target
            hooks.didTransferItem?(FS.url(changes[item].path, isDirectory: isDirectory[item])) { flag.set() }
        }
        var moved = [Bool](repeating: false, count: changes.count)
        /// Renames those that were waiting, one after another, for `item` to move away.
        func follow(_ item: Int) throws {
            var next = waiting[item]
            while let waiter = next, !moved[waiter] {
                if waiter == item { break }
                try move(waiter, to: targets[waiter])
                moved[waiter] = true
                next = waiting[waiter]
            }
        }
        func record(_ item: Int) {
            let url = FS.url(current[item], isDirectory: isDirectory[item])
            created.append(url)
            steps.append(RecordedStep(.renameBack(from: url, to: FS.url(changes[item].path, isDirectory: isDirectory[item]))))
        }

        do {
            for item in changes.indices where blocker[item] == nil {
                try move(item, to: targets[item])
                moved[item] = true
                try follow(item)
            }
            // What is left goes round in circles: one of each steps aside for the rest.
            for item in changes.indices where !moved[item] {
                try move(item, to: temporaryPath(for: changes[item].path, isDirectory: isDirectory[item]))
                moved[item] = true
                try follow(item)
                try move(item, to: targets[item])
            }
        } catch {
            for done in moves.reversed() where current[done.item] == done.to {
                if renameOne(done.to, to: done.from) == 0 { current[done.item] = done.from }
            }
            let stuck = changes.indices.filter { !current[$0].utf8.elementsEqual(changes[$0].path.utf8) }
            guard !stuck.isEmpty else { throw error }
            // Trying again is no use now, so this is not asked about.
            for item in stuck {
                record(item)
                errors.append(OperationError(
                    url: FS.url(changes[item].path, isDirectory: isDirectory[item]),
                    message: "\(error.localizedDescription). It is now named \u{201C}\(FS.name(current[item]))\u{201D}."
                ))
            }
            if error is CancellationError { throw error }
            return
        }
        changes.indices.forEach(record)
    }

    /// Beside `path`, under a name that still says what the item was, should it be left there.
    private func temporaryPath(for path: String, isDirectory: Bool) -> String {
        let name = FS.name(path)
        var (base, suffix) = isDirectory ? (name, "") : UniqueName.split(name)
        let marker = String(format: ".renaming-%06x", UInt32.random(in: 0...0xFF_FFFF))
        while (base + suffix + marker).utf8.count > 255 {
            if base.isEmpty { suffix.removeLast() } else { base.removeLast() }
        }
        return FS.join(FS.parent(path), base + suffix + marker)
    }

    private func duplicate(_ items: [URL]) async throws {
        let paths = items.map(FS.path)
        for path in paths {
            let size = try measure(path)
            totalItems += size.items
            totalBytes += size.bytes
        }
        for (url, path) in zip(items, paths) {
            let folder = FS.parent(path)
            let name = uniqueName(for: path, in: folder, style: .copySuffix)
            try await item(url) { try await place(path, into: folder, as: name, mode: .copy, records: true) }
        }
    }

    private func merge(_ sourceURL: URL, into targetURL: URL) async throws {
        let source = FS.path(sourceURL)
        // The target may be reached through a symlink; the source is what gets emptied.
        let target = FS.path(targetURL.resolvingSymlinksInPath())
        let checked: Void? = try await attempt(source) {
            let info = try FS.existingInfo(source)
            let targetInfo = try directoryInfo(target)
            guard FS.isDirectory(info) else { throw FS.Failure.posix(ENOTDIR) }
            // Before anything moves: the emptied folder would be refused only at the end.
            try refuseProtected(source, info)
            guard !FS.contains(info, path: target) else {
                throw FS.Failure("A folder cannot be merged into itself.")
            }
            if info.st_dev == targetInfo.st_dev {
                totalItems = 1
            } else {
                (totalItems, totalBytes) = try measure(source)
            }
        }
        guard checked != nil else { return }
        _ = try await mergeFolder(source, into: target, mode: .move, records: true)
    }

    // MARK: - Compress and extract

    /// Runs `work` with a hidden folder of its own in `folder`, so on the same volume, which is
    /// gone afterwards however the work ended.
    private func staging(in folder: String, _ work: (String) throws -> Void) throws {
        let staging = FS.join(folder, ".macexplorer-\(UUID().uuidString).partial")
        try FS.makeDirectory(staging)
        defer { FS.discard(staging) }
        try work(staging)
    }

    private func runTool(_ tool: String, _ arguments: [String], staging: String, output: String = "output") throws {
        try ArchiveService.run(
            tool, arguments, output: FS.join(staging, output), errors: FS.join(staging, "errors"),
            isCancelled: { flag.isSet },
            poll: {
                report()
                hooks.didPollArchiveTool?(tool, flag.set)
            }
        )
    }

    /// Renames something finished in a staging folder to a free name in `folder`.
    private func deliver(_ staged: String, to folder: String, as name: String, isDirectory: Bool) throws {
        try checkCancelled()
        let free = uniqueName(name, in: folder, style: .keepBoth, isDirectory: isDirectory)
        let target = FS.join(folder, free)
        let isFolder = FS.isDirectory(try FS.existingInfo(staged))
        // A folder that cannot be written cannot be moved to another one either.
        let info = try FS.existingInfo(staged)
        let readOnly = isFolder && info.st_mode & S_IWUSR == 0
        if readOnly { chmod(staged, info.st_mode & 0o7777 | S_IWUSR) }
        try commit(staged, to: target)
        if readOnly { chmod(target, info.st_mode & 0o7777) }
        record(FS.url(target, isDirectory: isFolder))
    }

    private func compress(_ items: [URL], format: ArchiveFormat) async throws {
        let paths = items.map(FS.path)
        guard let first = paths.first else { return }
        totalItems = 1
        isIndeterminate = true
        currentName = FS.name(first)
        for path in paths { totalBytes += try measure(path).bytes }
        report(force: true)

        _ = try await attempt(first) {
            let infos = try paths.map { path in
                do { return try FS.existingInfo(path) } catch {
                    throw FS.Failure(error.localizedDescription, path: path)
                }
            }
            let folder = FS.parent(first)
            var base = "Archive"
            if paths.count == 1 {
                base = FS.isDirectory(infos[0]) ? FS.name(first) : UniqueName.split(FS.name(first)).0
            }
            let name = base + "." + format.fileExtension
            currentName = name

            try staging(in: folder) { staging in
                let archive = FS.join(staging, "archive." + format.fileExtension)
                switch format {
                case .zip:
                    let options = ["-c", "-k", "--sequesterRsrc"]
                    // Given a symlink, ditto would archive what it points to.
                    if paths.count == 1, infos[0].st_mode & S_IFMT != S_IFLNK {
                        // For a file, "keepParent" would archive the folder it is in too.
                        let keep = FS.isDirectory(infos[0]) ? ["--keepParent"] : []
                        try runTool(ArchiveService.ditto, options + keep + [first, archive], staging: staging)
                    } else {
                        let clones = FS.join(staging, "items")
                        try FS.makeDirectory(clones)
                        let device = try FS.existingInfo(clones).st_dev
                        var copied: Int64 = 0
                        for (path, info) in zip(paths, infos) {
                            try copyTree(
                                path, to: FS.join(clones, FS.name(path)), canClone: info.st_dev == device,
                                copied: &copied
                            )
                        }
                        try runTool(ArchiveService.ditto, options + [clones, archive], staging: staging)
                    }
                case .sevenZip:
                    var arguments = ["-c", "--format", "7zip", "-f", archive]
                    for path in paths {
                        let name = FS.name(path)
                        // bsdtar reads "@name" as an archive to include, and "-name" as an option.
                        let special = name.utf8.first == UInt8(ascii: "@") || name.utf8.first == UInt8(ascii: "-")
                        let safe = special ? "./" + name : name
                        arguments += ["-C", FS.parent(path), safe]
                    }
                    try runTool(ArchiveService.bsdtar, arguments, staging: staging)
                }
                try deliver(archive, to: folder, as: name, isDirectory: false)
            }
        }
        finishItem(bytes: totalBytes)
    }

    private func text(of file: String, in folder: String) throws -> String {
        let data = try Data(contentsOf: FS.url(FS.join(folder, file), isDirectory: false))
        return String(decoding: data, as: UTF8.self)
    }

    /// Extracts into `contents`, which is made. The caller checks what arrived.
    private func unpack(_ source: String, format: ArchiveFormat, into contents: String, staging: String) throws {
        try FS.makeDirectory(contents)
        do {
            try runTool(ArchiveService.bsdtar, ["-x", "-f", source, "-C", contents], staging: staging)
        } catch let error as FS.Failure {
            // Zips from older Windows tools name files in a code page, which bsdtar has to be
            // told. CP437 is the one the zip format stands for.
            guard format == .zip, ArchiveService.isOnlyNameEncodingTrouble(try text(of: "errors", in: staging)) else {
                throw error
            }
            FS.discard(contents)
            try FS.makeDirectory(contents)
            do {
                try runTool(
                    ArchiveService.bsdtar, ["-x", "--options", "hdrcharset=CP437", "-f", source, "-C", contents],
                    staging: staging
                )
            } catch let error as FS.Failure {
                guard ArchiveService.isOnlyNameEncodingTrouble(try text(of: "errors", in: staging)) else {
                    throw error
                }
                throw FS.Failure("The archive\u{2019}s file names use an unsupported encoding.")
            }
        }
    }

    private func extract(_ url: URL) async throws {
        let archive = FS.path(url)
        totalItems = 1
        isIndeterminate = true
        currentName = FS.name(archive)
        _ = try await attempt(archive) {
            // An archive reached through a symlink is read from its target, extracted beside the link.
            let source = FS.path(url.resolvingSymlinksInPath())
            totalBytes = Int64(try FS.existingInfo(source).st_size)
            report(force: true)
            let format = try ArchiveService.checkSignature(source)

            let folder = FS.parent(archive)
            try staging(in: folder) { staging in
                try runTool(ArchiveService.bsdtar, ["-t", "-f", source], staging: staging, output: "listing")
                try ArchiveService.checkListing(text(of: "listing", in: staging))
                try runTool(ArchiveService.bsdtar, ["-tvvf", source], staging: staging, output: "format")
                try ArchiveService.checkFormat(text(of: "format", in: staging), of: archive)

                let contents = FS.join(staging, "contents")
                try unpack(source, format: format, into: contents, staging: staging)

                let links = try ArchiveService.symlinks(at: contents)
                if let link = links.first(where: { !ArchiveService.staysInside($0, root: contents) }) {
                    throw FS.Failure(
                        "The archive was not extracted: the link \u{201C}\(FS.name(link))\u{201D} points outside it."
                    )
                }
                try ArchiveService.copyQuarantine(from: source, to: contents)

                // Finder's metadata folder, should bsdtar not have merged it, is not an item.
                let names = try FS.children(contents).filter { $0 != "__MACOSX" }
                // One item goes out by itself, unless a link in it needs what is around it.
                if names.count == 1 {
                    let only = FS.join(contents, names[0])
                    let isDirectory = FS.isDirectory(try FS.existingInfo(only))
                    let selfContained = try ArchiveService.symlinks(at: only).allSatisfy {
                        $0 != only && ArchiveService.staysInside($0, root: only)
                    }
                    if selfContained {
                        try deliver(only, to: folder, as: names[0], isDirectory: isDirectory)
                        return
                    }
                }
                try deliver(
                    contents, to: folder, as: UniqueName.split(FS.name(archive)).0, isDirectory: true
                )
            }
        }
        finishItem(bytes: totalBytes)
    }
}

extension FileOperation {
    /// What the undo command names.
    var title: String {
        switch self {
        case .copy: "Copy"
        case .move: "Move"
        case .trash: "Move to Trash"
        case .deletePermanently: "Delete"
        case .createFolder: "New Folder"
        case .createFile: "New File"
        case .rename, .batchRename: "Rename"
        case .duplicate: "Duplicate"
        case .mergeInto: "Merge"
        case .compress: "Compress"
        case .extract: "Extract"
        case .setTags: "Tags"
        case .setXattr, .removeXattr: "Extended Attribute"
        }
    }
}
