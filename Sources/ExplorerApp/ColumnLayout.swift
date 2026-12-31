import ExplorerCore
import Foundation

/// Which of the table's columns are shown, in what order and how wide. Column ids are the raw
/// values of `SortKey`.
struct ColumnLayout: Codable, Equatable {
    var order: [String]
    var widths: [String: Double]
    var hidden: Set<String>

    static let `default` = ColumnLayout(
        order: [
            SortKey.name, .dateModified, .dateCreated, .dateAdded, .kind, .size, .fileExtension, .tags,
        ].map(\.rawValue),
        widths: [
            "name": 420, "dateModified": 190, "dateCreated": 190, "dateAdded": 190,
            "kind": 160, "size": 90, "fileExtension": 80, "tags": 100,
        ],
        hidden: ["dateCreated", "dateAdded", "fileExtension", "tags"]
    )

    static let minimumWidth = 60.0
    private static let key = "tableColumns"

    /// The user's layout, or the default. Reads UserDefaults, so not for UI tests.
    static func saved() -> ColumnLayout {
        let data = UserDefaults.standard.data(forKey: key)
        let layout = data.flatMap { try? JSONDecoder().decode(ColumnLayout.self, from: $0) }
        return layout?.repaired() ?? .default
    }

    /// Writes UserDefaults, so not for UI tests.
    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// Saved data may come from another version: every known column exactly once, a usable width
    /// for each, and the name never hidden.
    /// A column the saved data does not know comes back hidden.
    func repaired() -> ColumnLayout {
        let known = Self.default.order
        let added = Set(known).subtracting(self.order)
        var seen: Set<String> = []
        let order = (order + known).filter { known.contains($0) && seen.insert($0).inserted }
        var widths = Self.default.widths
        for (id, width) in self.widths where known.contains(id) && width.isFinite {
            widths[id] = max(width, Self.minimumWidth)
        }
        let hidden = hidden.union(added).intersection(known).subtracting([SortKey.name.rawValue])
        return ColumnLayout(order: order, widths: widths, hidden: hidden)
    }
}
