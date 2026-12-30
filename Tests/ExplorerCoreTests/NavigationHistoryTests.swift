import Foundation
import Testing
import ExplorerCore

private func folder(_ path: String) -> URL {
    URL(filePath: path, directoryHint: .isDirectory)
}

private func path(_ url: URL?) -> String? {
    url?.standardizedFileURL.path
}

@Suite struct NavigationHistoryTests {
    @Test func visitThenBackForward() {
        var history = NavigationHistory(start: folder("/a"))
        #expect(!history.canGoBack)
        #expect(!history.canGoForward)

        history.visit(folder("/b"))

        #expect(history.canGoBack)
        #expect(path(history.goBack()) == "/a")
        #expect(path(history.current) == "/a")
        #expect(history.canGoForward)
        #expect(path(history.goForward()) == "/b")
        #expect(path(history.current) == "/b")
        #expect(history.goForward() == nil)
    }

    @Test func visitClearsForward() {
        var history = NavigationHistory(start: folder("/a"))
        history.visit(folder("/b"))
        _ = history.goBack()

        history.visit(folder("/c"))

        #expect(!history.canGoForward)
        #expect(history.goForward() == nil)
        #expect(path(history.current) == "/c")
    }

    @Test func visitSameIsNoop() {
        var history = NavigationHistory(start: folder("/a"))
        history.visit(folder("/b"))
        _ = history.goBack()

        history.visit(URL(filePath: "/a", directoryHint: .notDirectory))

        #expect(!history.canGoBack)
        #expect(history.canGoForward)
    }

    @Test func upFromRootIsNil() {
        var history = NavigationHistory(start: folder("/"))

        #expect(!history.canGoUp)
        #expect(history.goUp() == nil)
        #expect(!history.canGoBack)
        #expect(NavigationHistory.parent(of: folder("/")) == nil)
    }

    @Test func upPushesHistory() {
        var history = NavigationHistory(start: folder("/a/b"))
        #expect(history.canGoUp)

        #expect(path(history.goUp()) == "/a")
        #expect(path(history.current) == "/a")
        #expect(path(history.goBack()) == "/a/b")
    }

    @Test func recentDedupedMax10() {
        var history = NavigationHistory(start: folder("/0"))
        #expect(history.recent.map { $0.path } == ["/0"])

        for i in 1...11 { history.visit(folder("/\(i)")) }
        history.visit(folder("/5"))

        #expect(history.recent.map { $0.path } == ["/5", "/11", "/10", "/9", "/8", "/7", "/6", "/4", "/3", "/2"])
    }

    @Test func recentFollowsBackAndForward() {
        var history = NavigationHistory(start: folder("/a"))
        history.visit(folder("/b"))

        _ = history.goBack()
        #expect(history.recent.map { $0.path } == ["/a", "/b"])
        _ = history.goForward()
        #expect(history.recent.map { $0.path } == ["/b", "/a"])
    }
}
