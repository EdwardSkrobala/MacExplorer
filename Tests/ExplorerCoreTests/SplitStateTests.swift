import Foundation
import Testing
@testable import ExplorerCore

struct SplitStateTests {
    private func place(_ path: String) -> WindowState {
        WindowState(history: NavigationHistory(start: URL(filePath: path, directoryHint: .isDirectory)), bookmark: nil, selection: [], scroll: nil)
    }

    @Test func splitSurvivesARoundTrip() throws {
        let split = SplitState(orientation: .horizontal, ratio: 0.3, second: place("/tmp/b"), isSecondActive: true)
        let tabs = TabModel(tabs: [Tab(place: place("/tmp/a"), split: split)])
        let state = WorkspaceState(windows: [.init(tabs: tabs)])
        let decoded = try #require(WorkspaceState.decode(state.encoded()))
        #expect(decoded.windows[0].tabs.tabs[0].split == split)
    }

    /// A version 1 file, which had no split fields.
    @Test func fileWithoutSplitStillLoads() throws {
        let state = WorkspaceState(windows: [.init(tabs: TabModel(tabs: [Tab(place: place("/tmp/a"))]))])
        let text = String(decoding: state.encoded(), as: UTF8.self)
        #expect(!text.contains("split") && text.contains("\"version\":2"))
        let old = text.replacingOccurrences(of: "\"version\":2", with: "\"version\":1")
        let decoded = try #require(WorkspaceState.decode(Data(old.utf8)))
        #expect(decoded.windows[0].tabs.tabs[0].split == nil)
    }

    @Test func ratioIsKeptInRange() {
        #expect(SplitState(orientation: .vertical, ratio: 7, second: place("/tmp")).ratio == 0.9)
        #expect(SplitState(orientation: .vertical, ratio: .nan, second: place("/tmp")).ratio == 0.5)
    }

    @Test func relativeSecondFolderDropsTheSplit() throws {
        var other = place("/tmp/b")
        other.path = "relative"
        let tab = Tab(place: place("/tmp/a"), split: SplitState(orientation: .vertical, second: other))
        let data = try JSONEncoder().encode(TabModel(tabs: [tab]))
        #expect(try JSONDecoder().decode(TabModel.self, from: data).tabs[0].split == nil)
    }

    @Test func switchPaneIsF6() {
        #expect(KeyBindings.defaults.command(for: KeyChord(key: "f6")) == .switchPane)
    }
}
