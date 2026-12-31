import Foundation
import Testing
@testable import ExplorerCore

@Suite struct ProjectBadgeAccessTests {
    private func may(_ path: String) -> Bool {
        ProjectBadge.mayDetect(
            in: URL(filePath: path, directoryHint: .isDirectory),
            home: URL(filePath: "/Users/x", directoryHint: .isDirectory)
        )
    }

    @Test(arguments: [
        "/Users/x/Desktop", "/Users/x/Documents/", "/Users/x/Downloads", "/Users/x/.Trash",
        "/Users/x/Library", "/Users/x/Library/Containers", "/Users/x/Library/Mobile Documents/a",
        "/Volumes/Disk",
    ])
    func protectedFoldersAreNotLookedInto(path: String) {
        #expect(!may(path))
    }

    @Test(arguments: [
        "/Users/x", "/Users/x/Documents/project", "/Users/x/Desktop/a", "/Users/x/Projects",
        "/Users/x/LibraryOfMine", "/Volumes/Disk/project", "/Volumes", "/Users/y/Documents",
    ])
    func otherFoldersAreLookedInto(path: String) {
        #expect(may(path))
    }
}
