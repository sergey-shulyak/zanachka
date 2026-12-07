import DesignSystem
import Foundation
import Testing

@Suite struct SyncProgressTests {
    @Test func percentCountsEveryStepOfTheSync() {
        #expect(SyncProgress(stage: .starting).percent == 0)
        #expect(SyncProgress(stage: .recent, overallDone: 1, overallTotal: 6).percent == 16)
        #expect(SyncProgress(stage: .recent, overallDone: 3, overallTotal: 6).percent == 50)
    }

    @Test func neverReaches100WhileRunning() {
        #expect(SyncProgress(stage: .recent, overallDone: 6, overallTotal: 6).percent == 99)
    }

    @Test func runningStepEasesTowardTheNextStepWithoutReachingIt() {
        let p = SyncProgress(stage: .recent, overallDone: 0, overallTotal: 6)
        let step = SyncProgress.stepDuration
        #expect(p.percent(stepElapsed: 0) == 0)
        #expect(p.percent(stepElapsed: step) == 13)
        #expect(p.percent(stepElapsed: 10 * step) == 15)
        let samples = stride(from: 0.0, through: 600, by: 2).map { p.percent(stepElapsed: $0) }
        #expect(samples == samples.sorted())
    }

    @Test func lastStepEndsAt99() {
        #expect(SyncProgress(stage: .recent, overallDone: 1, overallTotal: 2).percent(stepElapsed: 1000) == 99)
        #expect(SyncProgress(stage: .recent, overallDone: 2, overallTotal: 2).percent(stepElapsed: 0) == 99)
    }
}
