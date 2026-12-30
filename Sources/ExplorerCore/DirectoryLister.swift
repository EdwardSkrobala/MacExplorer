import Foundation

public enum ListingError: Error, Equatable {
    case accessDenied(URL)
    case notFound(URL)
    case notADirectory(URL)
    case other(URL, String)
    /// The listing task was cancelled; whoever cancelled it is not waiting for it.
    case cancelled
}

public enum DirectoryLister {
    static let nameKeys: Set<URLResourceKey> = [
        .hasHiddenExtensionKey, .isAliasFileKey, .isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey,
    ]
    private static let allKeys = nameKeys.union([
        .fileSizeKey, .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey,
        .localizedTypeDescriptionKey,
    ])

    /// Lists `folder`, in no particular order. Fails with `.cancelled` if the current task is cancelled.
    /// Touches the filesystem and blocks: never call on the main thread.
    public static func list(_ folder: URL, showHidden: Bool) throws(ListingError) -> [FileItem] {
        try list(folder, showHidden: showHidden, keys: allKeys)
    }

    /// Like `list`, but without metadata, for a fast first paint: size and dates are nil and
    /// `kind` is empty except for folders. A folder's name is its file name, which `list` may
    /// replace with a localized one. Cancellation is only noticed, as `.cancelled`, when it has
    /// to fall back to Foundation.
    /// Touches the filesystem and blocks: never call on the main thread.
    public static func listNames(_ folder: URL, showHidden: Bool) throws(ListingError) -> [FileItem] {
        // Foundation is the fallback, and words the errors.
        if let items = bulkNames(folder, showHidden: showHidden) { return items }
        return try list(folder, showHidden: showHidden, keys: nameKeys)
    }

    // Bits of the Finder flags, which `<sys/attr.h>` returns as part of the Finder info.
    private static let finderHasCustomIcon: UInt16 = 0x0400
    private static let finderIsAlias: UInt16 = 0x8000
    private static let finderExtensionHidden: UInt16 = 0x0010
    private static let finderHasBundle: UInt16 = 0x2000
    private static let finderInvisible: UInt16 = 0x4000

    /// The names listing, read with `getattrlistbulk`, which returns many entries per system call.
    /// Entries that a name, type and flags do not describe go through `item(for:)`.
    /// Nil if the directory cannot be read this way.
    static func bulkNames(_ folder: URL, showHidden: Bool) -> [FileItem]? {
        let resolved = folder.resolvingSymlinksInPath()
        var items: [FileItem] = []
        let complete = readEntries(of: resolved) { name, type, finderFlags, flags in
            let isHidden = name.hasPrefix(".") || flags & UInt32(UF_HIDDEN) != 0
                || finderFlags & finderInvisible != 0
            if isHidden, !showHidden { return }
            let isDirectory = type == VDIR.rawValue
            // Symlinks, possible packages and hidden extensions need a closer look.
            if type == VLNK.rawValue || finderFlags & finderExtensionHidden != 0
                || (isDirectory && (name.contains(".") || finderFlags & finderHasBundle != 0)) {
                if let item = item(for: resolved.appending(path: name), in: folder, keys: nameKeys) {
                    items.append(item)
                }
                return
            }
            items.append(FileItem(
                url: folder.appending(path: name, directoryHint: isDirectory ? .isDirectory : .notDirectory),
                name: name.replacingOccurrences(of: ":", with: "/"),
                isDirectory: isDirectory, isPackage: false, isHidden: isHidden,
                isSymlink: false, isBrokenSymlink: false,
                size: nil, dateModified: nil, dateCreated: nil, kind: isDirectory ? "Folder" : "",
                hasOwnIcon: finderFlags & (finderIsAlias | finderHasCustomIcon) != 0
            ))
        }
        return complete ? items : nil
    }

    /// Calls `body` with each entry of the directory. False if it cannot be read this way.
    private static func readEntries(
        of resolved: URL,
        _ body: (_ name: String, _ type: fsobj_type_t, _ finderFlags: UInt16, _ flags: UInt32) -> Void
    ) -> Bool {
        let descriptor = open(resolved.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        let wanted = attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_FNDRINFO) | attrgroup_t(ATTR_CMN_FLAGS)
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | wanted
        let size = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }

        while true {
            let count = getattrlistbulk(descriptor, &request, buffer, size, 0)
            if count == 0 { return true }
            if count < 0 { return false }
            var entry = buffer
            for _ in 0..<count {
                // Length, the attributes returned, then those in the order of their bits.
                var field = entry + MemoryLayout<UInt32>.size
                let returned = field.loadUnaligned(as: attribute_set_t.self)
                guard returned.commonattr & wanted == wanted else { return false }
                field += MemoryLayout<attribute_set_t>.size
                let reference = field.loadUnaligned(as: attrreference_t.self)
                let name = String(
                    cString: (field + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
                )
                field += MemoryLayout<attrreference_t>.size
                let type = field.loadUnaligned(as: fsobj_type_t.self)
                field += MemoryLayout<fsobj_type_t>.size
                // Big-endian, 8 bytes into the Finder info, for files and folders alike.
                let finderFlags = UInt16(bigEndian: (field + 8).loadUnaligned(as: UInt16.self))
                field += 32
                let flags = field.loadUnaligned(as: UInt32.self)
                entry += Int(entry.loadUnaligned(as: UInt32.self))
                body(name, type, finderFlags, flags)
            }
        }
    }

    /// Names of the entries with a custom icon; nil if they have to be asked one by one. Foundation
    /// has no key for that flag, and a system call per file is too slow for a large folder.
    private static func customIconNames(_ folder: URL) -> Set<String>? {
        var names: Set<String> = []
        let complete = readEntries(of: folder.resolvingSymlinksInPath()) { name, _, finderFlags, _ in
            if finderFlags & finderHasCustomIcon != 0 { names.insert(name) }
        }
        return complete ? names : nil
    }

    static func list(
        _ folder: URL, showHidden: Bool, keys: Set<URLResourceKey>
    ) throws(ListingError) -> [FileItem] {
        let contents: [URL]
        do {
            // Foundation does not follow a symlinked folder by itself.
            contents = try FileManager.default.contentsOfDirectory(
                at: folder.resolvingSymlinksInPath(),
                includingPropertiesForKeys: Array(keys),
                options: showHidden ? [] : .skipsHiddenFiles
            )
        } catch {
            throw listingError(error, folder: folder)
        }
        let customIcons = keys == allKeys ? customIconNames(folder) : nil
        return try items(for: contents, in: folder, keys: keys, customIcons: customIcons)
    }

    /// The items for the entries of `folder` that are still there.
    static func items(
        for contents: [URL], in folder: URL, keys: Set<URLResourceKey>, customIcons: Set<String>? = nil
    ) throws(ListingError) -> [FileItem] {
        // The slow part of a large listing, so a cancelled task stops here.
        var items: [FileItem] = []
        items.reserveCapacity(contents.count)
        for url in contents {
            guard !Task.isCancelled else { throw .cancelled }
            if let item = item(for: url, in: folder, keys: keys, customIcons: customIcons) { items.append(item) }
        }
        // Entries may have gone because the folder itself has, which is not an empty folder.
        if items.count < contents.count, isMissing(folder.resolvingSymlinksInPath()) {
            throw .notFound(folder)
        }
        return items
    }

    /// True only if there is certainly nothing there.
    private static func isMissing(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path(percentEncoded: false), &info) != 0 && errno == ENOENT
    }

    /// Nil if the entry has gone since its name was read.
    private static func item(
        for url: URL, in folder: URL, keys: Set<URLResourceKey>, customIcons: Set<String>? = nil
    ) -> FileItem? {
        let values = try? url.resourceValues(forKeys: keys)
        // Only asked when something is amiss, so that a listing pays no extra system call.
        if values?.isDirectory == nil || keys == allKeys && values?.localizedTypeDescription == nil,
           isMissing(url) {
            return nil
        }
        let isSymlink = values?.isSymbolicLink ?? false

        // A symlink's own values describe the link, so folder-ness comes from the target.
        var target = values
        var isBroken = false
        if isSymlink {
            let resolved = url.resolvingSymlinksInPath()
            isBroken = !FileManager.default.fileExists(atPath: resolved.path(percentEncoded: false))
            target = isBroken ? nil : try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        }
        let isPackage = target?.isPackage ?? false
        let isDirectory = (target?.isDirectory ?? false) && !isPackage
        let isRealDirectory = values?.isDirectory ?? false

        let fileName = url.lastPathComponent
        // The localized name costs a LaunchServices lookup (~40% of a large listing), and for
        // a plain file it only differs from the file name when the extension is hidden.
        var displayName = fileName
        // The names-only pass skips it for folders too: they rarely differ, and 10 000 lookups
        // would not fit the first-paint budget.
        if (isRealDirectory && keys == allKeys) || isSymlink || values?.hasHiddenExtension == true {
            displayName = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? fileName
        }
        return FileItem(
            url: folder.appending(
                path: fileName,
                directoryHint: isRealDirectory ? .isDirectory : .notDirectory
            ),
            name: displayName.replacingOccurrences(of: ":", with: "/"),
            isDirectory: isDirectory,
            isPackage: isPackage,
            isHidden: values?.isHidden ?? fileName.hasPrefix("."),
            isSymlink: isSymlink,
            isBrokenSymlink: isBroken,
            size: isDirectory || isRealDirectory ? nil : values?.fileSize.map(Int64.init),
            dateModified: values?.contentModificationDate,
            dateCreated: values?.creationDate,
            dateAdded: values?.addedToDirectoryDate,
            // Reading a value that was not prefetched would fetch it, so check the keys.
            kind: isDirectory ? "Folder" : keys == allKeys ? values?.localizedTypeDescription ?? "" : "",
            // Only asked of plain files: nothing else shares an icon.
            hasOwnIcon: !isSymlink && !isRealDirectory
                && (values?.isAliasFile == true || customIcons?.contains(fileName) ?? hasCustomIcon(url))
        )
    }

    /// The custom-icon flag of one file, read from its Finder info.
    private static func hasCustomIcon(_ url: URL) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        let path = url.path(percentEncoded: false)
        guard getxattr(path, "com.apple.FinderInfo", &info, info.count, 0, XATTR_NOFOLLOW) == info.count else {
            return false
        }
        return (UInt16(info[8]) << 8 | UInt16(info[9])) & finderHasCustomIcon != 0
    }

    private static func listingError(_ error: any Error, folder: URL) -> ListingError {
        let cocoa = error as NSError
        let posix = cocoa.userInfo[NSUnderlyingErrorKey] as? NSError
        if let posix, posix.domain == NSPOSIXErrorDomain {
            switch Int32(posix.code) {
            case EACCES, EPERM: return .accessDenied(folder)
            case ENOENT: return .notFound(folder)
            case ENOTDIR: return .notADirectory(folder)
            default: break
            }
        }
        if cocoa.domain == NSCocoaErrorDomain {
            switch CocoaError.Code(rawValue: cocoa.code) {
            case .fileReadNoPermission: return .accessDenied(folder)
            case .fileReadNoSuchFile, .fileNoSuchFile: return .notFound(folder)
            default: break
            }
        }
        return .other(folder, cocoa.localizedDescription)
    }
}
