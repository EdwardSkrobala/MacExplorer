import Foundation

public enum ListingError: Error, Equatable {
    case accessDenied(URL)
    case notFound(URL)
    case notADirectory(URL)
    case other(URL, String)
}

public enum DirectoryLister {
    private static let nameKeys: Set<URLResourceKey> = [
        .hasHiddenExtensionKey, .isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey,
    ]
    private static let allKeys = nameKeys.union([
        .fileSizeKey, .contentModificationDateKey, .creationDateKey, .localizedTypeDescriptionKey,
    ])

    /// Lists `folder`, in no particular order.
    /// Touches the filesystem and blocks: never call on the main thread.
    public static func list(_ folder: URL, showHidden: Bool) throws(ListingError) -> [FileItem] {
        try list(folder, showHidden: showHidden, keys: allKeys)
    }

    /// Like `list`, but without metadata, for a fast first paint: size and dates are nil and
    /// `kind` is empty except for folders. A folder's name is its file name, which `list` may
    /// replace with a localized one.
    /// Touches the filesystem and blocks: never call on the main thread.
    public static func listNames(_ folder: URL, showHidden: Bool) throws(ListingError) -> [FileItem] {
        try list(folder, showHidden: showHidden, keys: nameKeys)
    }

    private static func list(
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
        return contents.map { item(for: $0, in: folder, keys: keys) }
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
