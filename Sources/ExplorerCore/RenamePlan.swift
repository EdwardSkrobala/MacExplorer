import Foundation

/// How a batch rename makes new names. Extensions are never touched.
public enum RenameMode: Sendable {
    /// `text`, then the date, then the counter, joined by "_"; a counter may also go first.
    case format(text: String, counter: Counter?, date: DateStamp?)
    case replace(find: String, with: String, caseSensitive: Bool)
    case add(text: String, position: AffixPosition)
}

public enum AffixPosition: Sendable {
    case before, after
}

public struct Counter: Sendable {
    public var start: Int
    public var digits: Int
    public var position: AffixPosition

    public init(start: Int, digits: Int, position: AffixPosition) {
        self.start = start
        self.digits = digits
        self.position = position
    }
}

public struct DateStamp: Sendable {
    public enum Source: Sendable {
        case modified, created, today
    }

    public var source: Source
    public var format: String

    public init(source: Source, format: String = "yyyy-MM-dd") {
        self.source = source
        self.format = format
    }
}

public enum RenameProblem: Equatable, Sendable {
    case empty
    case invalidCharacter(Character)
    /// More than 255 UTF-8 bytes.
    case tooLong
    case duplicateInBatch
    case existsInFolder
    case unchanged
}

/// Something to point out about a name, which does not keep it from being used.
public enum RenameWarning: Equatable, Sendable {
    /// The item becomes hidden.
    case startsWithDot
    /// Before the extension or at the end; other file systems may not take it.
    case trailingSpaceOrDot
}

public struct RenamePreview: Sendable {
    public let item: FileItem
    /// The file name, as on disk.
    public let newName: String
    public let problem: RenameProblem?
    /// Only of what the rename would bring about, and only for a name without a problem.
    public let warnings: [RenameWarning]
}

/// What a batch rename would do. Pure: nothing is read from disk.
public struct RenamePlan {
    private static let maximumNameBytes = 255

    /// One preview per item, in the order given, which is also the order of numbering.
    /// `existingNames` are the file names in the folder, the items' own included. `now` is the
    /// date of `DateStamp.Source.today`. An item without the asked date gets no date.
    public static func preview(
        items: [FileItem], mode: RenameMode, existingNames: Set<String>, caseInsensitive: Bool, now: Date = Date()
    ) -> [RenamePreview] {
        func key(_ name: String) -> String { caseInsensitive ? name.lowercased() : name }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if case let .format(_, _, date?) = mode { formatter.dateFormat = date.format }

        let oldNames = items.map { $0.url.lastPathComponent }
        var newNames: [String] = []
        /// Old and new names without their extensions.
        var bases: [(old: String, new: String)] = []
        var problems: [RenameProblem?] = []
        for (index, item) in items.enumerated() {
            let old = oldNames[index]
            // Folders have no extension; packages are not `isDirectory`, and keep theirs.
            let (base, suffix) = item.isDirectory ? (old, "") : UniqueName.split(old)
            let newBase: String
            // Only what was typed is checked: a name on disk may hold ":" already.
            let typed: String
            switch mode {
            case let .format(text, counter, date):
                var name = text
                var stamp = ""
                if let date {
                    let value = switch date.source {
                    case .modified: item.dateModified
                    case .created: item.dateCreated
                    case .today: Optional(now)
                    }
                    stamp = value.map(formatter.string(from:)) ?? ""
                    name = joined(name, stamp)
                }
                if let counter {
                    let digits = String(counter.start + index)
                    let number = String(repeating: "0", count: max(0, counter.digits - digits.count)) + digits
                    name = counter.position == .before ? joined(number, name) : joined(name, number)
                }
                newBase = name
                typed = text + stamp
            case let .replace(find, replacement, caseSensitive):
                newBase = base.replacingOccurrences(
                    of: find, with: replacement, options: caseSensitive ? [] : .caseInsensitive
                )
                typed = newBase.utf8.elementsEqual(base.utf8) ? "" : replacement
            case let .add(text, position):
                newBase = position == .before ? text + base : base + text
                typed = text
            }

            let newName = newBase + suffix
            newNames.append(newName)
            bases.append((base, newBase))
            let problem: RenameProblem? = if newName.utf8.elementsEqual(old.utf8) {
                .unchanged
            } else if newBase.isEmpty || newName == "." || newName == ".." {
                .empty
            } else if let invalid = typed.first(where: { $0 == ":" || $0 == "/" || $0 == "\0" }) {
                .invalidCharacter(invalid)
            } else if newName.utf8.count > maximumNameBytes {
                .tooLong
            } else {
                nil
            }
            problems.append(problem)
        }

        var targets: [String: Int] = [:]
        for index in items.indices where problems[index] == nil {
            targets[key(newNames[index]), default: 0] += 1
        }
        for index in items.indices where problems[index] == nil && targets[key(newNames[index]), default: 0] > 1 {
            problems[index] = .duplicateInBatch
        }

        // A name is free if its item moves away. An item found to be stuck keeps its name, which
        // can stick another, so look until nothing changes.
        let existing = Set(existingNames.map(key))
        var changed = true
        while changed {
            changed = false
            let freed = Set(items.indices.filter { problems[$0] == nil }.map { key(oldNames[$0]) })
            let taken = existing.subtracting(freed)
                .union(items.indices.filter { problems[$0] != nil }.map { key(oldNames[$0]) })
            for index in items.indices where problems[index] == nil && taken.contains(key(newNames[index])) {
                problems[index] = .existsInFolder
                changed = true
            }
        }

        func trails(_ base: String, _ name: String) -> Bool {
            [base, name].contains { $0.hasSuffix(" ") || $0.hasSuffix(".") }
        }
        return items.indices.map { index in
            let (old, new) = (oldNames[index], newNames[index])
            var warnings: [RenameWarning] = []
            if problems[index] == nil {
                if new.hasPrefix("."), !old.hasPrefix(".") { warnings.append(.startsWithDot) }
                if trails(bases[index].new, new), !trails(bases[index].old, old) {
                    warnings.append(.trailingSpaceOrDot)
                }
            }
            return RenamePreview(item: items[index], newName: new, problem: problems[index], warnings: warnings)
        }
    }

    private static func joined(_ first: String, _ second: String) -> String {
        first.isEmpty || second.isEmpty ? first + second : first + "_" + second
    }
}
