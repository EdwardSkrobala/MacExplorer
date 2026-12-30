import ExplorerCore
import Foundation

/// Text of the table's metadata columns and the status bar.
@MainActor enum Formatters {
    private static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private static let bytes: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    static func dateModified(_ item: FileItem) -> String {
        item.dateModified.map(date.string(from:)) ?? ""
    }

    /// "--" for what has no size, empty while the metadata is still loading.
    static func size(_ item: FileItem) -> String {
        if let size = item.size { return self.size(bytes: size) }
        return item.kind.isEmpty ? "" : "--"
    }

    static func size(bytes count: Int64) -> String {
        // ByteCountFormatter says "Zero KB"; Finder says "Zero bytes".
        count == 0 ? "Zero bytes" : bytes.string(fromByteCount: count)
    }
}
