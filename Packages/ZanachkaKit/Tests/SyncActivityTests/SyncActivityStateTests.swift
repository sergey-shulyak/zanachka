import Foundation
import SyncActivity
import Testing

@Suite struct SyncActivityStateTests {
    @Test func carriesOnlyStagePercentAndFinished() throws {
        let data = try JSONEncoder().encode(SyncActivityState(stage: .recent, percent: 40))
        let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        #expect(Set(keys) == ["stage", "percent", "finished"])
    }

    @Test func eachPhaseHasItsOwnSymbol() {
        let states = [
            SyncActivityState(stage: .starting, percent: 0), SyncActivityState(stage: .recent, percent: 40),
            .done,
        ]
        #expect(Set(states.map(\.symbol)).count == states.count)
        #expect(SyncActivityState.done.finished && SyncActivityState.done.percent == 100)
    }
}
