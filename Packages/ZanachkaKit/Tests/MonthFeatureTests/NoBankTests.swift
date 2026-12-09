import Domain
import Foundation
import MonthFeature
import Store
import Testing

@MainActor @Suite struct NoBankTests {
    @Test func withoutABankNothingSyncsOrIsReported() async throws {
        let store = try Store.inMemory()
        // Bank rows another device brought in through iCloud must not ask this one to pull.
        try store.save(cursor: SyncCursor(id: "a", newest: Date().addingTimeInterval(-100 * 3600)))
        let c = Counter()
        let r = Recorder()
        let m = MonthModel(store: store, sync: { _ in c.hit() }, loadOlder: { _ in c.hit(); return true })
        m.reporter = r
        m.setBank(false)
        await m.refresh(force: false)
        await m.pullToSync()
        #expect(await m.loadOlderMonths() == false)
        #expect(c.count == 0)
        #expect(r.events.isEmpty)
        #expect(m.syncProgress == nil)
        #expect(!m.isStale)
    }

    @Test func connectingLaterRunsTheFirstSyncAndKeepsTypedEntries() async throws {
        let store = try Store.inMemory()
        let cash = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 100_000)
        let entry = try store.addManualEntry(from: cash.id, description: "Fake bakery", amountMinor: 4_500, categoryKey: "groceries")
        let c = Counter()
        let m = MonthModel(store: store, sync: { _ in c.hit() })
        m.setBank(false)
        await m.refresh(force: false)
        #expect(c.count == 0)

        m.setBank(true)
        await m.refresh(force: true)
        #expect(c.count == 1)
        #expect(m.overview?.days.flatMap(\.rows).contains { $0.id == entry.id } == true)
    }

    @Test func withoutABankTypedEntriesRefreshTheWidgets() async throws {
        let store = try Store.inMemory()
        let cash = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 100_000)
        let writes = Counter()
        let m = MonthModel(store: store)
        m.synced = { writes.hit() }
        await m.reload()
        m.setBank(false)
        await settle { writes.count == 1 }
        _ = try store.addManualEntry(from: cash.id, description: "Fake kiosk", amountMinor: 2_000, categoryKey: "groceries")
        await m.reload()
        await settle { writes.count == 2 }
        #expect(writes.count == 2)
    }

    @Test func withABankOnlySyncsRefreshTheWidgets() async throws {
        let store = try Store.inMemory()
        let cash = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 100_000)
        let writes = Counter()
        let m = MonthModel(store: store)
        m.synced = { writes.hit() }
        m.setBank(true)
        await m.reload()
        _ = try store.addManualEntry(from: cash.id, description: "Fake kiosk", amountMinor: 2_000, categoryKey: "groceries")
        await m.reload()
        await settle { false }
        #expect(writes.count == 0)
    }

    /// Lets the main actor run the tasks the model started.
    private func settle(until done: () -> Bool) async {
        for _ in 0..<50 where !done() { await Task.yield() }
    }
}
