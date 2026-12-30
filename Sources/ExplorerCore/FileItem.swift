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
    /// Nil for directories.
    public let size: Int64?
    public let dateModified: Date?
    public let dateCreated: Date?
    /// Localized type description, "Folder" for directories.
    public let kind: String

    public init(
        url: URL, name: String, isDirectory: Bool, isPackage: Bool, isHidden: Bool,
        isSymlink: Bool, isBrokenSymlink: Bool, size: Int64?, dateModified: Date?,
        dateCreated: Date?, kind: String
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymlink = isSymlink
        self.isBrokenSymlink = isBrokenSymlink
        self.size = size
        self.dateModified = dateModified
        self.dateCreated = dateCreated
        self.kind = kind
    }
}
