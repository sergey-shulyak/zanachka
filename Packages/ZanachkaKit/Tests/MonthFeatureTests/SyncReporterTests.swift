import DesignSystem
import Foundation
import MonthFeature
import Store
import Synchronization
import Testing

@MainActor final class Recorder: SyncReporter {
    var events: [String] = []
    var cancel: (@MainActor () -> Void)?

    func syncStarted(cancel: @escaping @MainActor () -> Void) {
        events.append("started")
        self.cancel = cancel
    }
    func syncProgressed(_ progress: SyncProgress) { events.append("progress") }
    func syncEnded(success: Bool) { events.append("ended \(success)") }
}

@MainActor @Suite struct SyncReporterTests {
    @Test func reportsStartAndEnd() async throws {
        let r = Recorder()
        let m = MonthModel(store: try Store.inMemory(), sync: { _ in })
        m.reporter = r
        await m.refresh()
        #expect(r.events == ["started", "ended true"])
    }

    @Test func loadOlderWaitsForARunningSyncAndIsReported() async throws {
        let order = Mutex<[String]>([])
        let r = Recorder()
        let m = MonthModel(
            store: try Store.inMemory(),
            sync: { _ in
                order.withLock { $0.append("sync") }
                try await Task.sleep(for: .milliseconds(100))
                order.withLock { $0.append("sync done") }
            },
            loadOlder: { _ in
                order.withLock { $0.append("older") }
                return true
            })
        m.reporter = r
        await m.pullToSync()
        #expect(await m.loadOlderMonths())
        #expect(order.withLock { $0 } == ["sync", "sync done", "older"])
        #expect(r.events == ["started", "ended true", "started", "ended true"])
    }

    @Test func loadOlderReportsAFailure() async throws {
        struct Failure: Error {}
        let m = MonthModel(store: try Store.inMemory(), loadOlder: { _ in throw Failure() })
        #expect(await m.loadOlderMonths() == false)
    }

    @Test func aCancelledLoadOlderIsAFailure() async throws {
        let r = Recorder()
        let m = MonthModel(store: try Store.inMemory(), loadOlder: { _ in try await Task.sleep(for: .seconds(10)); return true })
        m.reporter = r
        let load = Task { await m.loadOlderMonths() }
        while r.cancel == nil { await Task.yield() }
        r.cancel?()
        #expect(await load.value == false)
        #expect(r.events.last == "ended false")
    }

    @Test func expiryCancelsTheSyncWithoutAFailureNotice() async throws {
        let r = Recorder()
        let m = MonthModel(store: try Store.inMemory(), sync: { _ in try await Task.sleep(for: .seconds(10)) })
        m.reporter = r
        await m.pullToSync()
        while r.cancel == nil { await Task.yield() }
        r.cancel?()
        while r.events.count < 2 { await Task.yield() }
        #expect(r.events.last == "ended false")
        #expect(!m.syncFailed)
        #expect(m.syncProgress == nil)
    }
}
