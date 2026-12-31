import Foundation
import Testing
@testable import ExplorerCore

private func tab(_ name: String, pinned: Bool = false) -> Tab {
    Tab(place: WindowState(path: "/t/\(name)", bookmark: nil, back: [], forward: [], recent: [],
                           selection: ["/t/\(name)/x"], scroll: nil), isPinned: pinned)
}

private func names(_ model: TabModel) -> String {
    model.tabs.map { String($0.place.path.dropFirst(3)) }.joined()
}

struct TabModelTests {
    let a = tab("a"), b = tab("b"), c = tab("c")

    @Test func closingPicksTheRightNeighbourThenTheLeft() {
        var model = TabModel(tabs: [a, b, c], activeIndex: 1)
        model.close(b.id)
        #expect(model.active?.id == c.id)
        model.close(c.id)
        #expect(model.active?.id == a.id)
        model.close(a.id)
        #expect(model.active == nil && model.activeIndex == 0)
    }

    @Test func pinnedTabsStayLeftAndSurviveClosing() {
        var model = TabModel(tabs: [a, b, c], activeIndex: 0)
        model.setPinned(true, c.id)
        #expect(names(model) == "cab" && model.active?.id == a.id)
        #expect(model.close(c.id) == nil)
        model.move(b.id, to: 0)
        #expect(names(model) == "cba")
        model.move(c.id, to: 2)
        #expect(names(model) == "cba")
        #expect(model.closeOthers(than: b.id).map(\.id) == [a.id])
        #expect(names(model) == "cb" && model.active?.id == b.id)
        model.setPinned(false, c.id)
        #expect(names(model) == "cb" && model.close(c.id) != nil)
    }

    @Test func duplicateAndInsert() {
        var model = TabModel(tabs: [a, b])
        model.setColor(.manual(.teal), a.id)
        let copy = model.duplicate(a.id)!
        #expect(model.tabs.map(\.id) == [a.id, copy.id, b.id] && model.active?.id == copy.id)
        #expect(copy.place == a.place && copy.color == .manual(.teal))
        model.insert(c, activate: false)
        model.insert(c)
        #expect(model.tabs.count == 4 && model.active?.id == copy.id)
    }

    @Test func switching() {
        var model = TabModel(tabs: [a, b, c])
        model.selectPrevious()
        #expect(model.activeIndex == 2)
        model.selectNext()
        #expect(model.activeIndex == 0)
        model.selectNumber(2)
        #expect(model.activeIndex == 1)
        model.selectNumber(8)
        #expect(model.activeIndex == 1)
        model.selectNumber(9)
        #expect(model.activeIndex == 2)
    }
}

struct ClosedItemsStoreTests {
    @Test func keepsTwentyNewestFirstWithoutSelection() {
        var store = ClosedItemsStore()
        for i in 0..<25 { store.add(.tab(tab("\(i)"))) }
        store.add(.window(.init(tabs: TabModel())))
        #expect(store.items.count == 20)
        guard case .tab(let latest) = store.take() else { Issue.record("no tab"); return }
        #expect(latest.place.path == "/t/24" && latest.place.selection.isEmpty)
        #expect(store.items.count == 19 && store.take(at: 19) == nil)
    }
}

struct LiveTabIDTests {
    @Test func windowsStillOnScreenLeaveRecentlyClosed() {
        let live = tab("a"), other = tab("b")
        var store = ClosedItemsStore()
        store.add(.window(.init(tabs: TabModel(tabs: [live]))))
        store.add(.tab(other))
        store.removeWindows(sharing: [live.id])
        #expect(store.items.count == 1)
        guard case .tab(let kept) = store.take() else { Issue.record("no tab"); return }
        #expect(kept.id == other.id)
    }

    @Test func liveIDsAreReplacedKeepingOrderAndSelection() {
        let a = tab("a", pinned: true), b = tab("b")
        let model = TabModel(tabs: [a, b], activeIndex: 1)
        #expect(model.reidentified(avoiding: []) == model)
        let fresh = model.reidentified(avoiding: [b.id])
        #expect(fresh.tabs.map(\.place) == model.tabs.map(\.place) && fresh.activeIndex == 1)
        #expect(fresh.tabs[0].id == a.id && fresh.tabs[1].id != b.id)
    }
}

struct WorkspaceStateTests {
    private func state() -> WorkspaceState {
        var closed = ClosedItemsStore()
        closed.add(.tab(tab("z")))
        closed.add(.window(.init(tabs: TabModel(tabs: [tab("w")]))))
        var colored = tab("b")
        colored.color = .off
        let model = TabModel(tabs: [tab("a", pinned: true), colored], activeIndex: 1)
        return WorkspaceState(windows: [.init(tabs: model, frame: CGRect(x: 1, y: 2, width: 3, height: 4))],
                              recentlyClosed: closed)
    }

    @Test func savesAndLoadsInATemporaryFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "sub/Workspace.json")
        #expect(WorkspaceState.load(from: file) == nil)
        let saved = state()
        try saved.save(to: file)
        #expect(WorkspaceState.load(from: file) == saved)
        try Data("{".utf8).write(to: file)
        #expect(WorkspaceState.load(from: file) == nil)
    }

    @Test func corruptOrForeignDataIsNil() {
        #expect(WorkspaceState.sizeLimit == 1024 * 1024)
        #expect(WorkspaceState.decode(Data()) == nil)
        #expect(WorkspaceState.decode(Data(count: WorkspaceState.sizeLimit + 1)) == nil)
        let other = String(decoding: state().encoded(), as: UTF8.self)
            .replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        #expect(WorkspaceState.decode(Data(other.utf8)) == nil)
    }

    @Test func dropsInvalidTabsAndEmptyWindows() {
        var bad = tab("a")
        bad.place.path = "relative"
        let good = tab("b")
        let saved = WorkspaceState(windows: [
            .init(tabs: TabModel(tabs: [bad, good], activeIndex: 1)), .init(tabs: TabModel(tabs: [bad])),
        ])
        let loaded = WorkspaceState.decode(saved.encoded())
        #expect(loaded?.windows.map(\.tabs) == [TabModel(tabs: [good])])
    }
}

struct TabColorRulesTests {
    let home = URL(filePath: "/Users/me")

    private func top(_ path: String) -> String {
        TabColorRules.topLevelFolder(of: URL(filePath: path), home: home).lexicalPath
    }

    @Test func topLevelFolders() {
        #expect(top("/Users/me/Work/x/y") == "/Users/me/Work")
        #expect(top("/Users/me") == "/Users/me")
        #expect(top("/Volumes/Disk/a/b") == "/Volumes/Disk/a")
        #expect(top("/Volumes/Disk") == "/Volumes/Disk")
        #expect(top("/usr/local/bin") == "/usr")
        #expect(top("/") == "/")
    }

    @Test func sameRootSameColourAndPrecedence() {
        // Fixed values: the hash must not change between launches or versions.
        #expect(TabColorRules.paletteColor(for: URL(filePath: "/Users/me/Work")) == .green)
        let folder = URL(filePath: "/Users/me/Work/x")
        let none = TabColorRules()
        #expect(none.color(for: folder, projectRoot: nil, home: home) == .green)
        #expect(none.color(for: folder, projectRoot: folder, home: home) == TabColorRules.paletteColor(for: folder))
        let rules = TabColorRules(rules: [.init(prefix: "/Users/me/Work/", color: .pink)])
        #expect(rules.color(for: folder, projectRoot: nil, home: home) == .pink)
        #expect(rules.color(for: URL(filePath: "/Users/me/Work"), projectRoot: nil, home: home) == .pink)
        let sibling = URL(filePath: "/Users/me/Workbench")
        #expect(rules.color(for: sibling, projectRoot: nil, home: home) == TabColorRules.paletteColor(for: sibling))
        #expect(rules.color(for: folder, projectRoot: folder, home: home) == TabColorRules.paletteColor(for: folder))
        #expect(TabColorChoice.manual(.red).resolved(automatic: .pink) == .red)
        #expect(TabColorChoice.off.resolved(automatic: .pink) == nil)
        #expect(TabColorChoice.automatic.resolved(automatic: .pink) == .pink)
    }

    @Test func nearestProjectBelowHome() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let deep = base.appending(path: "repo/pkg/src", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        for marker in ["Gemfile", "repo/go.mod", "repo/pkg/package.json"] {
            try Data().write(to: base.appending(path: marker))
        }
        let badges = ProjectBadgeCache()
        let nearest = await TabColorRules.projectRoot(of: deep, home: base, badges: badges)
        #expect(nearest?.lexicalPath == base.appending(path: "repo/pkg").lexicalPath)
        #expect(await TabColorRules.projectRoot(of: base, home: base, badges: badges) == nil)
    }
}
