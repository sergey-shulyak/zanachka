@testable import DesignSystem
import Foundation
import Testing

@Suite struct RosetteSyncTests {
    @Test func loopStartsFromRest() {
        let pose = SyncPose(elapsed: 0, count: 6)
        #expect(pose.turn == 0)
        #expect(pose.breaths.allSatisfy { $0 == 1 })
    }

    @Test func turnsOnceIn90Seconds() {
        #expect(SyncPose(elapsed: 90, count: 1).turn == 360)
    }

    @Test func finsBreatheWithin4PercentAtTheirOwnRhythm() {
        let poses = stride(from: 0.0, through: 30, by: 0.1).map { SyncPose(elapsed: $0, count: 6) }
        #expect(poses.allSatisfy { $0.breaths.allSatisfy { abs($0 - 1) <= 0.04 + 1e-9 } })
        #expect(Set(SyncPose(elapsed: 10, count: 6).breaths).count > 3)
    }

    @Test func stillPoseLeavesEveryFinAtFullSize() {
        #expect(SyncPose.still.breath(3) == 1)
        #expect(SyncPose.still.turn == 0)
    }
}
