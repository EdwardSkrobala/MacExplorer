import Foundation

/// Explorer-style names that do not collide with what a folder already holds.
public enum UniqueName {
    public enum Style: Sendable {
        /// "New folder", "New folder (2)", …
        case newItem
        /// "Name - Copy.ext", "Name - Copy (2).ext", …
        case copySuffix
        /// "Name (2).ext", …
        case keepBoth
    }

    private static let maximumNameBytes = 255

    /// The first free name for `name` in `folder`, whose entries are `existing`. Pure: nothing is
    /// read from disk. `isDirectory` keeps a folder's dots from being taken for an extension.
    public static func next(
        for name: String, in folder: URL, style: Style, caseInsensitive: Bool, existing: Set<String>,
        isDirectory: Bool = false
    ) -> String {
        func key(_ name: String) -> String { caseInsensitive ? name.lowercased() : name }
        let taken = Set(existing.map(key))
        var (base, suffix) = isDirectory ? (name, "") : split(name)

        var number = 1
        while true {
            var marker = style == .copySuffix ? " - Copy" : ""
            if number > 1 { marker += " (\(number))" }
            while !base.isEmpty, (base + marker + suffix).utf8.count > maximumNameBytes { base.removeLast() }
            let candidate = base + marker + suffix
            if !taken.contains(key(candidate)) { return candidate }
            number += 1
        }
    }

    /// Splits off the last extension, dot included. A leading dot does not start one.
    private static func split(_ name: String) -> (String, String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let suffix = name[dot...]
        guard suffix.count > 1, !suffix.contains(" ") else { return (name, "") }
        return (String(name[..<dot]), String(suffix))
    }
}
