import Domain
import Foundation
import MonoAPI
import Store
import Synchronization
import Testing

@testable import BankSync

private let kyiv: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    return c
}()
private let now = try! Date("2026-10-20T12:00:00Z", strategy: .iso8601)

private func decode<T: Decodable>(_ json: String) -> T { try! JSONDecoder().decode(T.self, from: Data(json.utf8)) }

private func item(_ id: String, _ time: Int) -> StatementItem {
    decode(
        #"{"id":"\#(id)","time":\#(time),"description":"Fake shop","mcc":5411,"hold":false,"amount":-100,"operationAmount":-100,"currencyCode":980,"balance":0}"#)
}

/// Serves `perDay` fake rows a day and records every request; `failures` are thrown first, in order.
private final class FakeBank: MonobankClient {
    struct Call: Equatable { var from: Date, to: Date }
    let calls = Mutex<[Call]>([])
    let infoCalls = Mutex(0)
    let failures: Mutex<[MonobankError]>
    let perDay: Int
    let empty: Bool

    init(perDay: Int = 1, empty: Bool = false, failures: [MonobankError] = []) {
        self.perDay = perDay
        self.empty = empty
        self.failures = Mutex(failures)
    }

    func clientInfo() async throws(MonobankError) -> ClientInfo {
        infoCalls.withLock { $0 += 1 }
        return decode(#"{"accounts":[{"id":"fake-acc","type":"black","currencyCode":980,"maskedPan":["444433******0000"],"balance":500}],"jars":[{"id":"fake-jar","title":"Fake jar","currencyCode":980,"balance":100}]}"#)
    }

    func statement(account: String, from: Date, to: Date) async throws(MonobankError) -> [StatementItem] {
        if let failure = failures.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { throw failure }
        calls.withLock { $0.append(Call(from: from, to: to)) }
        if empty { return [] }
        let step = 86_400 / perDay
        let start = Int(from.timeIntervalSince1970), end = Int(to.timeIntervalSince1970)
        let times = stride(from: end - end % step, through: start, by: -step).filter { $0 >= start && $0 <= end }
        return times.prefix(MonobankAPI.pageSize).map { item("i\($0)", $0) }
    }
}

private func monthStart(_ offset: Int) -> Date {
    MonthKey(now, calendar: kyiv).shifted(-offset).interval(in: kyiv).start
}

@Suite struct BankSyncTests {
    @Test func aBankConnectedLaterKeepsEntriesTypedByHand() async throws {
        let store = try Store.inMemory()
        let cash = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 100_000, at: monthStart(2))
        let entry = try store.addManualEntry(from: cash.id, description: "Fake bakery", amountMinor: 4_500, categoryKey: "groceries", at: now)
        try await BankSync(client: FakeBank(), store: store, calendar: kyiv, now: { now }, sleep: { _ in }).sync()
        let rows = try store.monthOverview(MonthKey(now, calendar: kyiv), today: now, calendar: kyiv).days.flatMap(\.rows)
        #expect(rows.contains { $0.id == entry.id })
        #expect(rows.count > 1)
        #expect(try store.balance(of: cash.id, at: now) == 95_500)
    }

    @Test func loadsTheCurrentMonthFirstThenThreeMonths() async throws {
        let store = try Store.inMemory()
        let bank = FakeBank()
        try await BankSync(client: bank, store: store, calendar: kyiv, now: { now }, sleep: { _ in }).sync()
        let calls = bank.calls.withLock { $0 }
        #expect(calls.first == .init(from: monthStart(0), to: now))
        #expect(calls.map(\.from).contains(monthStart(2)))
        #expect(calls.allSatisfy { $0.to.timeIntervalSince($0.from) <= MonobankAPI.window })
        #expect(try store.cursor(for: "fake-acc") == SyncCursor(id: "fake-acc", oldest: monthStart(2), newest: now))
        let rows = try store.transactions()
        #expect(rows.allSatisfy { $0.occurredAt >= monthStart(2) && $0.currency == "UAH" })
        #expect(try store.accounts().map(\.kind).sorted() == ["card", "jar"])
    }

    @Test func waitsOutARateLimitAndPagesPast500Items() async throws {
        let store = try Store.inMemory()
        let bank = FakeBank(perDay: 48, failures: [.rateLimited(wait: 61, status: 429)])
        let waits = Mutex<[TimeInterval]>([])
        try await BankSync(client: bank, store: store, calendar: kyiv, now: { now }, sleep: { s in waits.withLock { $0.append(s) } })
            .sync(months: 1)
        #expect(waits.withLock { $0 } == [61])
        // Half-hourly rows over 19 days and 15 hours: 943 rows, two pages.
        #expect(bank.calls.withLock { $0.count } == 2)
        #expect(try store.transactions().count == 943)
    }

    @Test func resumesAfterAnInterruptedSyncWithoutRefetching() async throws {
        let store = try Store.inMemory()
        let first = FakeBank()
        let sync = { (bank: FakeBank) in BankSync(client: bank, store: store, calendar: kyiv, now: { now }, sleep: { _ in }) }
        try await sync(first).sync(months: 1)

        let failing = FakeBank(failures: [.http(status: 500)])
        await #expect(throws: MonobankError.http(status: 500)) { try await sync(failing).sync() }

        let second = FakeBank()
        try await sync(second).sync()
        let froms = second.calls.withLock { $0.map(\.from) }
        #expect(!froms.contains(monthStart(0)))
        #expect(froms.contains(monthStart(2)))
        #expect(try store.cursor(for: "fake-acc").oldest == monthStart(2))
    }

    @Test func skipsAccountsSyncedRecentlyAndCountsOnlyRequestSteps() async throws {
        let store = try Store.inMemory()
        let make = { (bank: FakeBank, at: Date) in BankSync(client: bank, store: store, calendar: kyiv, now: { at }, sleep: { _ in }) }
        let steps = Mutex<[SyncPhase]>([])
        try await make(FakeBank(), now).sync { step in if step.done > 0 { steps.withLock { $0.append(step.phase) } } }
        // One card, three months, newest first.
        let month = MonthKey(now, calendar: kyiv)
        #expect(steps.withLock { $0 } == [.history(month), .history(month.shifted(-1)), .history(month.shifted(-2))])

        let soon = FakeBank()
        try await make(soon, now + 300).sync()
        #expect(soon.calls.withLock { $0.isEmpty })
        // Balances and credit limits still refresh when no statement is due.
        #expect(soon.infoCalls.withLock { $0 } == 1)

        steps.withLock { $0 = [] }
        let later = FakeBank()
        try await make(later, now + 900).sync { step in if step.done > 0 { steps.withLock { $0.append(step.phase) } } }
        #expect(steps.withLock { $0 } == [.recent])
        #expect(later.calls.withLock { $0.allSatisfy { $0.from == now - BankSync.recheck } })
        #expect(try store.lastSynced() == now + 900)
    }

    @Test func recentRereadDropsRowsTheBankNoLongerReturns() async throws {
        let store = try Store.inMemory()
        try await BankSync(client: FakeBank(), store: store, calendar: kyiv, now: { now }, sleep: { _ in }).sync()
        let stale = { (id: String, at: Date) in
            BankTransaction(
                id: StableID.transaction(account: "fake-acc", statement: id), accountID: StableID.account("fake-acc"),
                occurredAt: at, description: "Cancelled hold", amountMinor: -500, currency: "UAH", isHold: true)
        }
        try store.save(transactions: [stale("hold", now - 2 * 86_400 + 7), stale("old", now - 20 * 86_400 + 7)])

        try await BankSync(client: FakeBank(), store: store, calendar: kyiv, now: { now + 900 }, sleep: { _ in }).sync()
        // The recent one is gone; the one outside the re-read window is left alone.
        #expect(try store.transactions().filter { $0.description == "Cancelled hold" }.map(\.occurredAt) == [now - 20 * 86_400 + 7])
    }

    @Test func usesTheTokenChecksClientInfo() async throws {
        let store = try Store.inMemory()
        let bank = FakeBank()
        let info = try await bank.clientInfo()
        try await BankSync(client: bank, store: store, calendar: kyiv, now: { now }, sleep: { _ in }).sync(info: info)
        #expect(bank.infoCalls.withLock { $0 } == 1)
        #expect(try store.accounts().count == 2)
    }

    @Test func skipsAccountsTheUserLeftOut() async throws {
        let store = try Store.inMemory()
        let bank = FakeBank()
        try await BankSync(client: bank, store: store, calendar: kyiv, now: { now }, sleep: { _ in }).sync(only: [StableID.account("other-acc")])
        #expect(bank.calls.withLock { $0 }.isEmpty)
        #expect(try store.accounts().count == 2)
    }

    @Test func loadsOlderMonthsOnRequest() async throws {
        let store = try Store.inMemory()
        let make = { (bank: FakeBank) in BankSync(client: bank, store: store, calendar: kyiv, now: { now }, sleep: { _ in }) }
        try await make(FakeBank()).sync()
        let bank = FakeBank()
        try await make(bank).loadOlder(months: 2)
        #expect(try store.cursor(for: "fake-acc").oldest == monthStart(4))
        #expect(bank.calls.withLock { $0 }.allSatisfy { $0.to <= monthStart(2) })
    }

    @Test func loadOlderReportsOneStepPerCardAndSaysWhenNothingIsOlder() async throws {
        let store = try Store.inMemory()
        let make = { (bank: FakeBank) in BankSync(client: bank, store: store, calendar: kyiv, now: { now }, sleep: { _ in }) }
        try await make(FakeBank()).sync()
        let steps = Mutex<[SyncStep]>([])
        let found = try await make(FakeBank()).loadOlder { step in steps.withLock { $0.append(step) } }
        #expect(found)
        let seen = steps.withLock { $0 }
        #expect(seen.map(\.overallDone) == [0, 1])
        #expect(seen.allSatisfy { $0.overallTotal == 1 })
        #expect(seen.allSatisfy { if case .older = $0.phase { true } else { false } })
        #expect(try store.cursor(for: "fake-acc").oldest == monthStart(3))
        #expect(try await make(FakeBank(empty: true)).loadOlder() == false)
        #expect(try store.cursor(for: "fake-acc").oldest == monthStart(4))
    }

    @Test func mapsForeignOperationsAndHashesIDs() {
        let account: MonobankAccount = decode(#"{"id":"fake-acc","type":"black","currencyCode":980,"balance":0}"#)
        var foreign = item("x", 1_790_000_000)
        foreign.currencyCode = 840
        foreign.operationAmount = -250
        let t = BankSync.transaction(foreign, account: account)
        #expect(t.opCurrency == "USD" && t.opAmountMinor == -250 && t.currency == "UAH")
        #expect(t.id == StableID.transaction(account: "fake-acc", statement: "x"))
        #expect(BankSync.transaction(item("y", 1), account: account).opCurrency == nil)
    }

    @Test func plansEveryStepBeforeFetching() async throws {
        let store = try Store.inMemory()
        let steps = Mutex<[SyncStep]>([])
        try await BankSync(client: FakeBank(), store: store, calendar: kyiv, now: { now }, sleep: { _ in })
            .sync { step in steps.withLock { $0.append(step) } }
        let first = steps.withLock { $0 }
        #expect(first.allSatisfy { $0.overallTotal == 3 })
        #expect(first.map(\.overallDone) == [0, 1, 1, 2, 2, 3])
        steps.withLock { $0 = [] }
        try await BankSync(client: FakeBank(), store: store, calendar: kyiv, now: { now + 900 }, sleep: { _ in })
            .sync(months: 1) { step in steps.withLock { $0.append(step) } }
        #expect(steps.withLock { $0 }.map(\.overallTotal) == [1, 1])
    }
}
