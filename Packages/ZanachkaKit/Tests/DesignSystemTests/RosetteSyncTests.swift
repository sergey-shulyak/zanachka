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

@Suite struct RosetteFlickTests {
    func speed(_ t: Double, kick: Bool) -> Double {
        let h = 0.001
        return (SyncPose(elapsed: t + h, count: 1, kick: kick).turn - SyncPose(elapsed: t, count: 1, kick: kick).turn) / h
    }

    @Test func flickStartsFromThePullAngleAtFullSpeed() {
        #expect(SyncPose(elapsed: 0, count: 1, startTurn: -20, kick: true).turn == -20)
        #expect(abs(speed(0, kick: true) - SyncPose.flickSpeed) < 1)
    }

    @Test func flickSlowsSmoothlyToTheSteadyTurn() {
        let speeds = stride(from: 0.0, through: 6, by: 0.05).map { speed($0, kick: true) }
        #expect(zip(speeds, speeds.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(abs(speed(6, kick: true) - SyncPose.speed) < 0.1)
        #expect(abs(speed(3, kick: false) - SyncPose.speed) < 0.001)
    }

    @Test func flickAddsAboutATurnThird() {
        let extra = SyncPose(elapsed: 10, count: 1, kick: true).turn - SyncPose(elapsed: 10, count: 1).turn
        #expect((110...125).contains(extra))
    }
}
