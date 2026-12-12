import MonthFeature
import Testing
import UserNotifications

@testable import AppFeature

@Suite struct SyncSessionTests {
    @Test func percentNeverGoesBackAndStaysInRange() {
        #expect(SyncSession.monotonic(40, after: 55) == 55)
        #expect(SyncSession.monotonic(60, after: 55) == 60)
        #expect(SyncSession.monotonic(-3, after: 0) == 0)
        #expect(SyncSession.monotonic(140, after: 0) == 100)
    }

    @Test func noticeOnlyInTheBackgroundAndWhenAllowed() {
        #expect(SyncNotice.choose(success: true, inBackground: true, status: .authorized) == .finished)
        #expect(SyncNotice.choose(success: false, inBackground: true, status: .provisional) == .stopped)
        #expect(SyncNotice.choose(success: true, inBackground: false, status: .authorized) == nil)
        #expect(SyncNotice.choose(success: true, inBackground: true, status: .denied) == nil)
        #expect(SyncNotice.choose(success: false, inBackground: true, status: .notDetermined) == nil)
    }

    @Test func noNoticeWhenTheSystemTaskCarriedTheSyncToItsEnd() {
        #expect(SyncNotice.choose(success: true, inBackground: true, status: .authorized, carriedByTask: true) == nil)
        #expect(SyncNotice.choose(success: false, inBackground: true, status: .authorized, carriedByTask: true) == nil)
        #expect(SyncNotice.choose(success: true, inBackground: true, status: .authorized, carriedByTask: false) == .finished)
        #expect(SyncNotice.choose(success: false, inBackground: true, status: .authorized, carriedByTask: false) == .stopped)
    }
}
