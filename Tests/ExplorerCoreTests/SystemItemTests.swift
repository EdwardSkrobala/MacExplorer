import Foundation
import Testing
@testable import ExplorerCore

/// By the rule alone: no test may ever ask for a real system item to be removed.
@Suite struct SystemItemTests {
    @Test func systemItemsAreRecognised() {
        for path in ["/", "/Applications", "/Users", "/opt", "/Volumes/Disk"] {
            #expect(FileSystem.isSystemItem(path, flags: 0), "\(path)")
        }
        #expect(FileSystem.isSystemItem("/usr/local", flags: UInt32(SF_NOUNLINK)))
        #expect(FileSystem.isSystemItem("/usr/bin", flags: UInt32(SF_RESTRICTED)))
        for path in ["/Applications/Some.app", "/Users/someone/file", "/Volumes/Disk/file", "/private/tmp/x"] {
            #expect(!FileSystem.isSystemItem(path, flags: 0), "\(path)")
        }
    }
}
