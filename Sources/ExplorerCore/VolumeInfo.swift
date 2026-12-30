import Foundation

public struct VolumeInfo: Sendable, Equatable {
    public let name: String
    public let availableBytes: Int64

    /// The volume `url` is on. Touches the filesystem: never call on the main thread.
    public static func of(_ url: URL) throws -> VolumeInfo {
        // Free space changes, so nothing cached on the URL will do.
        var url = url
        url.removeAllCachedResourceValues()
        let values = try url.resourceValues(forKeys: [
            .volumeLocalizedNameKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        guard let name = values.volumeLocalizedName,
              let available = availableBytes(
                  importantUsage: values.volumeAvailableCapacityForImportantUsage,
                  plain: values.volumeAvailableCapacity
              )
        else { throw CocoaError(.fileReadUnknown) }
        return VolumeInfo(name: name, availableBytes: available)
    }

    /// The capacity for important usage counts purgeable space, but some volumes report it as
    /// zero or not at all.
    static func availableBytes(importantUsage: Int64?, plain: Int?) -> Int64? {
        if let importantUsage, importantUsage > 0 { return importantUsage }
        return plain.map(Int64.init) ?? importantUsage
    }
}
