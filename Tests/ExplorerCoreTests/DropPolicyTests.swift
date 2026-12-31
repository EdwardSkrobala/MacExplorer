import Foundation
import Testing
@testable import ExplorerCore

@Suite struct DropPolicyTests {
    private let mounts = ["/", "/Volumes/USB"]
    private func url(_ path: String) -> URL { URL(filePath: path) }

    private func operation(
        _ source: String, _ folder: String, option: Bool = false, command: Bool = false
    ) -> DropOperation? {
        DropPolicy.operation(
            sources: [url(source)], into: url(folder), mounts: mounts, option: option, command: command
        )
    }

    @Test func sameVolumeMovesAndAnotherCopies() {
        #expect(operation("/a/file", "/b") == .move)
        #expect(operation("/a/file", "/Volumes/USB") == .copy)
        #expect(operation("/Volumes/USB/file", "/b") == .copy)
        #expect(operation("/Volumes/USB/x/file", "/Volumes/USB/y") == .move)
        // A name that only starts like a mount point is not under it.
        #expect(operation("/a/file", "/Volumes/USB 2") == .move)
    }

    @Test func optionCopiesAndCommandMoves() {
        #expect(operation("/a/file", "/b", option: true) == .copy)
        #expect(operation("/a/file", "/Volumes/USB", command: true) == .move)
        #expect(operation("/a/file", "/a", option: true) == .copy)
    }

    @Test func nothingOntoItselfADescendantOrWhereItIs() {
        for (option, command) in [(false, false), (true, false), (false, true)] {
            #expect(operation("/a/folder", "/a/folder", option: option, command: command) == nil)
            #expect(operation("/a/folder", "/a/folder/in/it", option: option, command: command) == nil)
        }
        #expect(operation("/a/folder", "/a/folder 2") == .move)
        #expect(operation("/a/file", "/a") == nil)
    }

    @Test func aFileRowMeansTheCurrentFolder() {
        let current = url("/a")
        #expect(DropPolicy.destination(hovered: url("/a/file"), isFolder: false, current: current) == current)
        #expect(DropPolicy.destination(hovered: url("/a/sub"), isFolder: true, current: current) == url("/a/sub"))
        #expect(DropPolicy.destination(hovered: nil, isFolder: false, current: current) == current)
    }
}
