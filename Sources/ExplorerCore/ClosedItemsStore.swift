import Foundation

/// A tab or a window that was closed.
public enum ClosedItem: Codable, Equatable, Sendable {
    case tab(Tab)
    case window(WorkspaceState.Window)
}

/// Recently Closed: the last 20 closed tabs and windows. Persisted as part of `WorkspaceState`.
public struct ClosedItemsStore: Codable, Equatable, Sendable {
    public static let limit = 20

    /// Most recently closed first.
    public private(set) var items: [ClosedItem] = []

    public init() {}

    public init(from decoder: any Decoder) throws {
        let stored = try decoder.singleValueContainer().decode([ClosedItem].self)
        items = Array(stored.filter { item in
            switch item {
            case .tab(let tab): tab.place.path.hasPrefix("/")
            case .window(let window): !window.tabs.tabs.isEmpty
            }
        }.prefix(Self.limit))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(items)
    }

    /// Records an item. Its selection and scroll are not kept; an empty window is ignored.
    public mutating func add(_ item: ClosedItem) {
        switch item {
        case .tab(let tab):
            items.insert(.tab(Self.trimmed(tab)), at: 0)
        case .window(var window):
            guard !window.tabs.tabs.isEmpty else { return }
            window.tabs = TabModel(tabs: window.tabs.tabs.map(Self.trimmed), activeIndex: window.tabs.activeIndex)
            items.insert(.window(window), at: 0)
        }
        if items.count > Self.limit { items.removeLast() }
    }

    /// Takes out the item to restore: ⌘⇧T is `take(at: 0)`. Nil if there is none there.
    public mutating func take(at index: Int = 0) -> ClosedItem? {
        items.indices.contains(index) ? items.remove(at: index) : nil
    }

    /// Forgets the closed windows holding any of these tabs: they are back on screen.
    public mutating func removeWindows(sharing ids: Set<UUID>) {
        items.removeAll { item in
            guard case .window(let window) = item else { return false }
            return window.tabs.tabs.contains { ids.contains($0.id) }
        }
    }

    private static func trimmed(_ tab: Tab) -> Tab {
        var tab = tab
        tab.place.selection = []
        tab.place.scroll = nil
        return tab
    }
}
