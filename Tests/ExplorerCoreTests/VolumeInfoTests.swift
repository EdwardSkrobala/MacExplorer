import Foundation
import Testing
import ExplorerCore

@Suite struct VolumeInfoTests {
    @Test func volumeInfoOfHome() throws {
        let info = try VolumeInfo.of(.homeDirectory)

        #expect(!info.name.isEmpty)
        #expect(info.availableBytes > 0)
    }
}
