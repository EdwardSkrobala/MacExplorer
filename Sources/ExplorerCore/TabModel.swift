import Foundation

/// The second pane of a split tab. The first is the tab's own `place`.
public struct SplitState: Codable, Equatable, Sendable {
    /// Vertical has the panes side by side, horizontal one above the other.
    public enum Orientation: String, Codable, Sendable { case vertical, horizontal }

    public var orientation: Orientation
    /// The first pane's share of the room, within `ratios`.
    public var ratio: Double
    public var second: WindowState
    public var isSecondActive: Bool

    public static let ratios = 0.1...0.9

    public init(
        orientation: Orientation, ratio: Double = 0.5, second: WindowState, isSecondActive: Bool = false
    ) {
        self.orientation = orientation
        self.ratio = ratio.isFinite ? min(max(ratio, Self.ratios.lowerBound), Self.ratios.upperBound) : 0.5
        self.second = second
        self.isSecondActive = isSecondActive
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            orientation: try values.decode(Orientation.self, forKey: .orientation),
            ratio: try values.decode(Double.self, forKey: .ratio),
            second: try values.decode(WindowState.self, forKey: .second),
            isSecondActive: try values.decode(Bool.self, forKey: .isSecondActive)
        )
    }
}

/// One tab as kept across launches: where it was, whether it is pinned, and its colour.
public struct Tab: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Folder, history, selection and scroll. Sort is kept per folder, by `FolderViewStore`.
    public var place: WindowState
    /// Changed only through `TabModel.setPinned`, which keeps pinned tabs on the left.
    public fileprivate(set) var isPinned: Bool
    public var color: TabColorChoice
    /// Nil for one pane.
    public var split: SplitState?

    public init(
        id: UUID = UUID(), place: WindowState, isPinned: Bool = false, color: TabColorChoice = .automatic,
        split: SplitState? = nil
    ) {
        self.id = id
        self.place = place
        self.isPinned = isPinned
        self.color = color
        self.split = split
    }
}

/// The tabs of one window, in strip order: pinned ones first. `activeIndex` is always valid unless
/// there are no tabs, when it is 0. Unknown ids are ignored.
public struct TabModel: Codable, Equatable, Sendable {
    public private(set) var tabs: [Tab]
    public private(set) var activeIndex: Int

    /// Moves pinned tabs to the left, drops repeated ids and puts `activeIndex` in range.
    public init(tabs: [Tab] = [], activeIndex: Int = 0) {
        var seen = Set<UUID>()
        let unique = tabs.filter { seen.insert($0.id).inserted }
        self.tabs = unique.filter(\.isPinned) + unique.filter { !$0.isPinned }
        let active = tabs.indices.contains(activeIndex) ? tabs[activeIndex].id : nil
        self.activeIndex = self.tabs.firstIndex { $0.id == active }
            ?? max(0, min(activeIndex, self.tabs.count - 1))
    }

    /// Tabs whose path is not absolute are dropped.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try values.decode([Tab].self, forKey: .tabs)
        let index = try values.decode(Int.self, forKey: .activeIndex)
        let active = stored.indices.contains(index) ? stored[index].id : nil
        var valid = stored.filter { $0.place.path.hasPrefix("/") }
        for index in valid.indices where valid[index].split?.second.path.hasPrefix("/") == false {
            valid[index].split = nil
        }
        self.init(tabs: valid, activeIndex: valid.firstIndex { $0.id == active } ?? index)
    }

    /// The same tabs, with a new id for each whose id is in `live`, so that no two share one.
    public func reidentified(avoiding live: Set<UUID>) -> TabModel {
        var model = self
        for index in model.tabs.indices where live.contains(model.tabs[index].id) {
            model.tabs[index].id = UUID()
        }
        return model
    }

    public var active: Tab? { tabs.indices.contains(activeIndex) ? tabs[activeIndex] : nil }

    public subscript(id: UUID) -> Tab? { tabs.first { $0.id == id } }

    private var pinnedCount: Int { tabs.prefix(while: \.isPinned).count }

    // MARK: - Opening and closing

    /// Adds `tab` at `index`, or at the end, kept on its side of the pinned boundary. A tab
    /// already here is not added again.
    public mutating func insert(_ tab: Tab, at index: Int? = nil, activate: Bool = true) {
        guard self[tab.id] == nil else { return }
        let activeID = active?.id
        let target = clamped(index ?? tabs.count, pinned: tab.isPinned, count: tabs.count)
        tabs.insert(tab, at: target)
        select(activate ? tab.id : activeID ?? tab.id)
    }

    /// A copy with a new id, right of the original (after the pinned tabs if it is pinned, as
    /// the copy is pinned too), made active. The app copies the live history.
    @discardableResult public mutating func duplicate(_ id: UUID) -> Tab? {
        guard let index = index(of: id) else { return nil }
        var copy = tabs[index]
        copy.id = UUID()
        insert(copy, at: index + 1)
        return copy
    }

    /// Close Tab: nil, and nothing happens, for a pinned tab.
    @discardableResult public mutating func close(_ id: UUID) -> Tab? {
        self[id]?.isPinned == false ? remove(id) : nil
    }

    /// Takes a tab out, pinned or not, as when it is dragged to another window. If it was active,
    /// the tab to its right becomes so, or else the one to its left.
    @discardableResult public mutating func remove(_ id: UUID) -> Tab? {
        guard let index = index(of: id) else { return nil }
        let tab = tabs.remove(at: index)
        if index < activeIndex || activeIndex == tabs.count { activeIndex = max(0, activeIndex - 1) }
        return tab
    }

    /// Close Other Tabs: keeps `id` and the pinned tabs. Returns those closed, in strip order.
    @discardableResult public mutating func closeOthers(than id: UUID) -> [Tab] {
        guard index(of: id) != nil else { return [] }
        let activeID = active?.id
        let closed = tabs.filter { $0.id != id && !$0.isPinned }
        tabs.removeAll { $0.id != id && !$0.isPinned }
        select(activeID.flatMap { self[$0]?.id } ?? id)
        return closed
    }

    // MARK: - Arranging

    /// Drag to reorder. `index` is the place it ends up at, kept on its side of the pinned boundary.
    public mutating func move(_ id: UUID, to index: Int) {
        guard let from = self.index(of: id), let activeID = active?.id else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: clamped(index, pinned: tab.isPinned, count: tabs.count))
        select(activeID)
    }

    /// Pinning puts a tab last among the pinned; unpinning, first among the others.
    public mutating func setPinned(_ pinned: Bool, _ id: UUID) {
        guard let index = index(of: id), tabs[index].isPinned != pinned, let activeID = active?.id else { return }
        var tab = tabs.remove(at: index)
        tab.isPinned = pinned
        tabs.insert(tab, at: pinnedCount)
        select(activeID)
    }

    public mutating func setColor(_ color: TabColorChoice, _ id: UUID) {
        if let index = index(of: id) { tabs[index].color = color }
    }

    /// Keeps a tab's place up to date.
    public mutating func setPlace(_ place: WindowState, _ id: UUID) {
        if let index = index(of: id) { tabs[index].place = place }
    }

    public mutating func setSplit(_ split: SplitState?, _ id: UUID) {
        if let index = index(of: id) { tabs[index].split = split }
    }

    // MARK: - Switching

    public mutating func select(_ id: UUID) {
        if let index = index(of: id) { activeIndex = index }
    }

    /// ⌃Tab; wraps round.
    public mutating func selectNext() { step(1) }

    /// ⌃⇧Tab; wraps round.
    public mutating func selectPrevious() { step(-1) }

    /// ⌘1–⌘8 go to that tab, if there is one; ⌘9 to the last.
    public mutating func selectNumber(_ number: Int) {
        let index = number == 9 ? tabs.count - 1 : number - 1
        if (1...9).contains(number), tabs.indices.contains(index) { activeIndex = index }
    }

    private mutating func step(_ by: Int) {
        if !tabs.isEmpty { activeIndex = (activeIndex + by + tabs.count) % tabs.count }
    }

    private func index(of id: UUID) -> Int? { tabs.firstIndex { $0.id == id } }

    private func clamped(_ index: Int, pinned: Bool, count: Int) -> Int {
        pinned ? max(0, min(index, pinnedCount)) : max(pinnedCount, min(index, count))
    }
}
