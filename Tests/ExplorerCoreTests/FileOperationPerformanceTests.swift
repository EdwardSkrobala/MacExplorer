import Foundation
import Testing
@testable import ExplorerCore

struct FileOperationPerformanceTests {
    @Test func manySmallFiles() async throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let from = try tmp.dir("from")
        let to = try tmp.dir("to")
        for index in 0..<10_000 { try tmp.file("from/\(index)", bytes: 16) }

        let start = ContinuousClock.now
        let handle = await Answers().start(.copy([from], to: to), on: FileOperationQueue())
        var updates: [OperationProgress] = []
        for await update in handle.progress { updates.append(update) }
        let result = await handle.result
        print("copy of 10000 files: \(ContinuousClock.now - start)")

        #expect(result.errors.isEmpty)
        #expect(updates.last?.completedItems == 10_000)
        #expect(zip(updates, updates.dropFirst()).allSatisfy {
            $0.completedItems <= $1.completedItems && $0.completedBytes <= $1.completedBytes
        })
        #expect(updates.allSatisfy { ($0.eta ?? 0) >= 0 })
        #expect(ContinuousClock.now - start < .seconds(60))
    }
}
