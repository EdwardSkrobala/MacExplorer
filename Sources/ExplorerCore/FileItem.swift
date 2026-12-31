import Foundation

/// One entry of a folder listing.
public struct FileItem: Hashable, Sendable, Identifiable {
    public var id: URL { url }
    /// As listed: symlinks are not resolved.
    public let url: URL
    /// Display name (`FileManager.displayName` semantics, `:` shown as `/`).
    public let name: String
    /// True for folders and symlinks resolving to folders; false for packages.
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymlink: Bool
    public let isBrokenSymlink: Bool
    /// Nil for directories, until one has been added up.
    public var size: Int64?
    public let dateModified: Date?
    public let dateCreated: Date?
    /// When the item was put into its folder.
    public let dateAdded: Date?
    /// Localized type description, "Folder" for directories.
    public let kind: String
    /// A Finder alias file, or a file with a custom icon: its icon is not its type's.
    public let hasOwnIcon: Bool
    /// Empty in a listing; filled in once read.
    public var tags: [FileTag] = []

    /// Of the display name, so empty if the name hides it. Stored: sorting compares it often.
    public let fileExtension: String

    /// The extension whose icon this item shares with every such file; nil if it needs its own.
    public var sharedIconExtension: String? {
        guard !isDirectory, !isPackage, !isSymlink, !hasOwnIcon, !url.pathExtension.isEmpty else { return nil }
        return url.pathExtension
    }

    public init(
        url: URL, name: String, isDirectory: Bool, isPackage: Bool, isHidden: Bool,
        isSymlink: Bool, isBrokenSymlink: Bool, size: Int64?, dateModified: Date?,
        dateCreated: Date?, dateAdded: Date? = nil, kind: String, hasOwnIcon: Bool = false
    ) {
        self.url = url
        self.name = name
        fileExtension = (name as NSString).pathExtension
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymlink = isSymlink
        self.isBrokenSymlink = isBrokenSymlink
        self.size = size
        self.dateModified = dateModified
        self.dateCreated = dateCreated
        self.dateAdded = dateAdded
        self.kind = kind
        self.hasOwnIcon = hasOwnIcon
    }
}
