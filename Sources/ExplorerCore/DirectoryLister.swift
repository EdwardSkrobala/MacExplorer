import Foundation

public enum ListingError: Error, Equatable {
    case accessDenied(URL)
    case notFound(URL)
    case notADirectory(URL)
    case other(URL, String)
}

public enum DirectoryLister {
    static let nameKeys: Set<URLResourceKey> = [
        .hasHiddenExtensionKey, .isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey,
    ]
    private static let allKeys = nameKeys.union([
        .fileSizeKey, .contentModificationDateKey, .creationDateKey, .localizedTypeDescriptionKey,
    ])

    /// Lists `folder`, in no particular order. Fails with `.other` if the current task is cancelled.
    /// Touches the filesystem and blocks: never call on the main thread.
    public static func list(_ folder: URL, showHidden: Bool) throws(ListingError) -> [FileItem] {
        try list(folder, showHidden: showHidden, keys: allKeys)
    }

    /// Like `list`, but without metadata, for a fast first paint: size and dates are nil and
    /// `kind` is empty except for folders. A folder's name is its file name, which `list` may
    /// replace with a localized one.
    /// Touches the filesystem and blocks: never call on the main thread.
    public static func listNames(_ folder: URL, showHidden: Bool) throws(ListingError) -> [FileItem] {
        // Foundation is the fallback, and words the errors.
        if let items = bulkNames(folder, showHidden: showHidden) { return items }
        return try list(folder, showHidden: showHidden, keys: nameKeys)
    }

    // Bits of the Finder flags, which `<sys/attr.h>` returns as part of the Finder info.
    private static let finderExtensionHidden: UInt16 = 0x0010
    private static let finderHasBundle: UInt16 = 0x2000
    private static let finderInvisible: UInt16 = 0x4000

    /// The names listing, read with `getattrlistbulk`, which returns many entries per system call.
    /// Entries that a name, type and flags do not describe go through `item(for:)`.
    /// Nil if the directory cannot be read this way.
    static func bulkNames(_ folder: URL, showHidden: Bool) -> [FileItem]? {
        let resolved = folder.resolvingSymlinksInPath()
        let descriptor = open(resolved.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        let wanted = attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_FNDRINFO) | attrgroup_t(ATTR_CMN_FLAGS)
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | wanted
        let size = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }

        var items: [FileItem] = []
        while true {
            let count = getattrlistbulk(descriptor, &request, buffer, size, 0)
            if count == 0 { return items }
            if count < 0 { return nil }
            var entry = buffer
            for _ in 0..<count {
                // Length, the attributes returned, then those in the order of their bits.
                var field = entry + MemoryLayout<UInt32>.size
                let returned = field.loadUnaligned(as: attribute_set_t.self)
                guard returned.commonattr & wanted == wanted else { return nil }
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

                let isHidden = name.hasPrefix(".") || flags & UInt32(UF_HIDDEN) != 0
                    || finderFlags & finderInvisible != 0
                if isHidden, !showHidden { continue }
                let isDirectory = type == VDIR.rawValue
                // Symlinks, possible packages and hidden extensions need a closer look.
                if type == VLNK.rawValue || finderFlags & finderExtensionHidden != 0
                    || (isDirectory && (name.contains(".") || finderFlags & finderHasBundle != 0)) {
                    items.append(item(for: resolved.appending(path: name), in: folder, keys: nameKeys))
                    continue
                }
                items.append(FileItem(
                    url: folder.appending(path: name, directoryHint: isDirectory ? .isDirectory : .notDirectory),
                    name: name.replacingOccurrences(of: ":", with: "/"),
                    isDirectory: isDirectory, isPackage: false, isHidden: isHidden,
                    isSymlink: false, isBrokenSymlink: false,
                    size: nil, dateModified: nil, dateCreated: nil, kind: isDirectory ? "Folder" : ""
                ))
            }
        }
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
        // The slow part of a large listing, so a cancelled task stops here.
        return try contents.map { url throws(ListingError) in
            guard !Task.isCancelled else { throw .other(folder, "cancelled") }
            return item(for: url, in: folder, keys: keys)
        }
    }

    private static func item(for url: URL, in folder: URL, keys: Set<URLResourceKey>) -> FileItem {
        let values = try? url.resourceValues(forKeys: keys)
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
            // Reading a value that was not prefetched would fetch it, so check the keys.
            kind: isDirectory ? "Folder" : keys == allKeys ? values?.localizedTypeDescription ?? "" : ""
        )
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
