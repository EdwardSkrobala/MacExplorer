import Foundation
import Testing
@testable import ExplorerCore

@Suite struct VolumeInfoTests {
    @Test func volumeInfoOfHome() throws {
        let info = try VolumeInfo.of(.homeDirectory)

        #expect(!info.name.isEmpty)
        #expect(info.availableBytes > 0)
    }

    /// Some volumes do not report the capacity for important usage.
    @Test func freeSpaceFallsBackToPlainCapacity() {
        #expect(VolumeInfo.availableBytes(importantUsage: 7, plain: 5) == 7)
        #expect(VolumeInfo.availableBytes(importantUsage: nil, plain: 5) == 5)
        #expect(VolumeInfo.availableBytes(importantUsage: 0, plain: 5) == 5)
        #expect(VolumeInfo.availableBytes(importantUsage: nil, plain: nil) == nil)
    }
}
