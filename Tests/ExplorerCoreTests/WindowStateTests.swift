import Foundation
import Testing

@testable import ExplorerCore

@Suite struct WindowStateTests {
    private func folder(_ path: String) -> URL { URL(filePath: path, directoryHint: .isDirectory) }

    private let sample = WindowState(
        path: "/a/b", bookmark: Data([1, 2]), back: ["/", "/a"], forward: ["/c"], recent: ["/a/b", "/a"],
        selection: ["/a/b/x"], scroll: .init(path: "/a/b/w", offset: 3.5)
    )

    @Test func encodesVersionedJSONAndReadsItBack() throws {
        let data = WindowState.encode([sample])
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["version"] as? Int == 1)
        #expect((json["windows"] as? [Any])?.count == 1)
        #expect(WindowState.decode(data) == [sample])
    }

    @Test(arguments: [
        "", "junk", "[]", #"{"version":2,"windows":[]}"#, #"{"windows":[]}"#,
        #"{"version":1,"windows":[{"back":[]}]}"#,
    ])
    func unknownOrCorruptDataIsIgnored(_ text: String) {
        #expect(WindowState.decode(Data(text.utf8)) == nil)
    }

    @Test func aRelativeCurrentPathIsIgnored() {
        var state = sample
        state.path = "a/b"
        #expect(WindowState.decode(WindowState.encode([state])) == [])
    }

    @Test func historyRoundTripsAndIsCappedAtFiftyEachSide() {
        var history = NavigationHistory(start: folder("/0"))
        for index in 1...120 { history.visit(folder("/\(index)")) }
        for _ in 1...60 { _ = history.goBack() }
        let state = WindowState(history: history, bookmark: nil, selection: [], scroll: nil)
        #expect(state.path == "/60")
        #expect(state.back.count == 50 && state.back.first == "/10" && state.back.last == "/59")
        #expect(state.forward.count == 50 && state.forward.last == "/61")

        var restored = state.history
        #expect(restored.current.lexicalPath == "/60")
        #expect(restored.recent.map(\.lexicalPath) == history.recent.map(\.lexicalPath))
        #expect(restored.goForward()?.lexicalPath == "/61")
        #expect(restored.goBack()?.lexicalPath == "/60")
        #expect(restored.goBack()?.lexicalPath == "/59")
    }

    private func resolve(_ path: String, existing: Set<String>, bookmark: Data? = nil) -> WindowState.Resolution {
        WindowState.resolveFolder(path: path, bookmark: bookmark, home: folder("/home")) {
            existing.contains($0.lexicalPath)
        }
    }

    @Test func aMissingFolderFallsBackToTheNearestParentThenHome() {
        #expect(resolve("/a/b/c", existing: ["/a/b/c"]) == .saved)
        #expect(resolve("/a/b/c", existing: ["/", "/a"]) == .fallback(folder("/a")))
        #expect(resolve("/a/b/c", existing: []) == .fallback(folder("/home")))
    }

    @Test func aBookmarkFollowsARenamedFolder() throws {
        let root = URL.temporaryDirectory.appending(path: "WindowStateTests-\(UUID().uuidString)")
        let old = root.appending(path: "old"), new = root.appending(path: "new")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bookmark = try old.bookmarkData()
        try FileManager.default.moveItem(at: old, to: new)

        let resolution = WindowState.resolveFolder(path: old.lexicalPath, bookmark: bookmark, home: folder("/home"))
        guard case .moved(let url) = resolution else { return #expect(Bool(false), "\(resolution)") }
        #expect(url.lastPathComponent == "new")
    }

    @Test func upToFiveHundredSelectedAreKeptAndBeyondThatOnlyTheFirst() {
        let name = { (index: Int) in "/a/\(index)" }
        #expect(WindowState.selectionToStore(0..<0, path: name) == [])
        #expect(WindowState.selectionToStore(0..<500, path: name).count == 500)
        #expect(WindowState.selectionToStore(7..<508, path: name) == ["/a/7"])
        #expect(WindowState.selectionToStore(IndexSet(0..<50_000), path: name) == ["/a/0"])
    }

    @Test func relocatingRewritesEverythingInTheFolder() {
        var state = sample
        state.relocate(from: folder("/a/b"), to: folder("/z"))
        #expect(state.path == "/z" && state.recent == ["/z", "/a"])
        #expect(state.selection == ["/z/x"] && state.scroll?.path == "/z/w")
    }
}

/// The state is encoded on the main thread, which the cap on the selection keeps cheap.
@Suite(.serialized) struct WindowStatePerformanceTests {
    @Test func theLargestStateEncodesAndDecodesQuickly() {
        let long = "/Users/someone/" + String(repeating: "folder with a long name/", count: 6)
        let paths = (0..<WindowState.selectionLimit).map { "\(long)item \($0)" }
        let history = Array(paths.prefix(50))
        let state = WindowState(
            path: long, bookmark: Data(count: 2000), back: history, forward: history,
            recent: Array(paths.prefix(10)), selection: paths, scroll: .init(path: long, offset: 1)
        )
        var data = Data()
        let encoding = ContinuousClock().measure { data = WindowState.encode([state]) }
        let decoding = ContinuousClock().measure { _ = WindowState.decode(data) }
        print("windowState: \(data.count) bytes, encode \(encoding), decode \(decoding)")
        #expect(encoding < .milliseconds(10))
        #expect(decoding < .milliseconds(10))
    }
}
