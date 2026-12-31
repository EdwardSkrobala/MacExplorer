import Testing
@testable import ExplorerCore

@MainActor struct KeepAwakeTests {
    private let backend = RecordingPowerBackend()

    @Test func isOffAtFirstAndTheDisplayMaySleep() {
        let awake = KeepAwake(backend: backend)
        #expect(!awake.isOn)
        #expect(!awake.keepsDisplayOn)
        #expect(backend.held == [])
    }

    @Test func togglingHoldsAndReleases() {
        let awake = KeepAwake(backend: backend)
        awake.toggle()
        #expect(awake.mode == .indefinitely)
        #expect(backend.held == [.system])
        awake.toggle()
        #expect(awake.mode == nil)
        #expect(backend.held == [])
    }

    @Test func changingTheModeHoldsOneAssertion() {
        let awake = KeepAwake(backend: backend)
        awake.start(.oneHour)
        awake.start(.fourHours)
        #expect(backend.held == [.system])
        awake.stop()
        #expect(backend.held == [])
    }

    @Test func keepDisplayOnAddsAndRemovesTheSecondAssertion() {
        let awake = KeepAwake(backend: backend)
        awake.keepsDisplayOn = true
        #expect(backend.held == [])
        awake.start(.indefinitely)
        #expect(backend.held == [.system, .display])
        awake.keepsDisplayOn = false
        #expect(backend.held == [.system])
        awake.keepsDisplayOn = true
        awake.stop()
        #expect(backend.held == [])
    }

    @Test func durationsAreAsNamed() {
        #expect(KeepAwakeMode.allCases.map { $0.duration?.components.seconds } == [nil, 900, 3600, 7200, 14400, nil])
    }

    @Test func expiryReleases() async {
        let (ticks, timer) = AsyncStream.makeStream(of: Void.self)
        let awake = KeepAwake(backend: backend, wait: { _ in for await _ in ticks { return } })
        await withCheckedContinuation { expired in
            awake.start(.quarterHour)
            awake.onChange = { expired.resume() }
            timer.yield()
        }
        #expect(!awake.isOn)
        #expect(backend.held == [])
    }

    @Test func aReplacedTimerDoesNotTurnItOff() async throws {
        let awake = KeepAwake(backend: backend, wait: { try await Task.sleep(for: $0 / 90_000) })
        awake.start(.quarterHour)  // 10 ms
        awake.start(.indefinitely)
        try await Task.sleep(for: .milliseconds(50))
        #expect(awake.mode == .indefinitely)
        #expect(backend.held == [.system])
    }

    @Test func untilOperationsFinishFollowsThem() {
        let awake = KeepAwake(backend: backend)
        awake.operationsRunning = true
        awake.start(.untilOperationsFinish)
        awake.operationsRunning = true
        #expect(backend.held == [.system])
        awake.operationsRunning = false
        #expect(!awake.isOn)
        #expect(backend.held == [])
    }

    @Test func untilOperationsFinishWithNoneRunningIsOff() {
        let awake = KeepAwake(backend: backend)
        awake.start(.indefinitely)
        awake.start(.untilOperationsFinish)
        #expect(!awake.isOn)
        #expect(backend.held == [])
    }

    @Test func otherModesOutlastOperations() {
        let awake = KeepAwake(backend: backend)
        awake.operationsRunning = true
        awake.start(.indefinitely)
        awake.operationsRunning = false
        #expect(awake.isOn)
    }

    @Test func theSystemAcceptsTheRealAssertions() throws {
        let real = IOKitPowerBackend()
        for kind in PowerAssertionKind.allCases {
            real.release(try #require(real.create(kind)))
        }
    }
}
