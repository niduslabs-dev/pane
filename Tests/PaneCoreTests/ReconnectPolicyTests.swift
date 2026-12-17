import Testing

@testable import PaneCore

@Suite struct ReconnectPolicyTests {
    private let policy = ReconnectPolicy(maxAttempts: 5, initialDelay: .milliseconds(500), maxDelay: .seconds(4))

    @Test func doublesUpToTheCap() {
        let delays = (1...5).map { policy.delay(beforeAttempt: $0) }
        #expect(delays == [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(4)])
    }

    @Test func givesUpAfterTheLastAttempt() {
        #expect(policy.delay(beforeAttempt: 6) == nil)
        #expect(policy.delay(beforeAttempt: 0) == nil)
    }

    @Test func aRegisteredEmulatorGetsEveryTryThenTheCard() {
        let steps = (0...5).map { policy.step(failedReconnects: $0, isRegistered: true) }
        #expect(
            steps == [
                .retry(after: .milliseconds(500)), .retry(after: .seconds(1)), .retry(after: .seconds(2)),
                .retry(after: .seconds(4)), .retry(after: .seconds(4)), .giveUp,
            ])
    }

    @Test func anUnregisteredOneIsLetGoAfterTwoFailedReconnects() {
        let steps = (0...2).map { policy.step(failedReconnects: $0, isRegistered: false) }
        #expect(steps == [.retry(after: .milliseconds(500)), .retry(after: .seconds(1)), .letGo])
    }
}
