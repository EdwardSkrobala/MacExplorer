import Foundation

public struct VolumeInfo: Sendable, Equatable {
    public let name: String
    public let availableBytes: Int64

    /// The volume `url` is on. Touches the filesystem: never call on the main thread.
    public static func of(_ url: URL) throws -> VolumeInfo {
        // Free space changes, so nothing cached on the URL will do.
        var url = url
        url.removeAllCachedResourceValues()
        let values = try url.resourceValues(
            forKeys: [.volumeLocalizedNameKey, .volumeAvailableCapacityForImportantUsageKey]
        )
        guard let name = values.volumeLocalizedName,
              let available = values.volumeAvailableCapacityForImportantUsage
        else { throw CocoaError(.fileReadUnknown) }
        return VolumeInfo(name: name, availableBytes: available)
    }
}
