import ExplorerCore
import Foundation

/// Text of the table's metadata columns.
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
        // ByteCountFormatter says "Zero KB"; Finder says "Zero bytes".
        if item.size == 0 { return "Zero bytes" }
        if let size = item.size { return bytes.string(fromByteCount: size) }
        return item.kind.isEmpty ? "" : "--"
    }
}
