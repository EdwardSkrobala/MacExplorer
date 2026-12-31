import Foundation

/// A bounded map that drops what was used longest ago.
struct LRU<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    let limit: Int
    private var values: [Key: Value] = [:]
    /// Least recently used first.
    private(set) var keys: [Key] = []

    init(limit: Int) { self.limit = limit }

    mutating func value(for key: Key) -> Value? {
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }

    mutating func set(_ value: Value, for key: Key) {
        if values.updateValue(value, forKey: key) == nil {
            keys.append(key)
            if keys.count > limit { values[keys.removeFirst()] = nil }
        } else {
            touch(key)
        }
    }

    mutating func remove(_ key: Key) {
        if values.removeValue(forKey: key) != nil { keys.removeAll { $0 == key } }
    }

    mutating func removeAll() {
        values = [:]
        keys = []
    }

    /// Without counting as a use.
    func peek(_ key: Key) -> Value? { values[key] }

    private mutating func touch(_ key: Key) {
        guard keys.last != key, let index = keys.lastIndex(of: key) else { return }
        keys.remove(at: index)
        keys.append(key)
    }
}

/// The modification date of what is at `url`, following links. Touches the filesystem.
func modificationStamp(_ url: URL) -> Date? {
    var info = stat()
    guard stat(url.lexicalPath, &info) == 0 else { return nil }
    return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
}
