import Domain
import Foundation
import GRDB
import Store
import Testing

@Suite struct ManualTrackerTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return c
    }()

    func date(_ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: 12))! }

    func rows(_ s: Store) throws -> [MonthOverview.Row] {
        try s.monthOverview(MonthKey(date(1), calendar: calendar), today: date(28), calendar: calendar).days.flatMap(\.rows)
    }

    @Test func migrationKeepsOldEntriesAsExpenses() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v17")
        try queue.write { db in
            try db.execute(sql: #"INSERT INTO "manualEntries" ("id", "holdingID", "amountMinor") VALUES ('e1', 'h1', 500)"#)
        }
        try migrate(queue)
        let store = try Store(database: queue)
        let e = try #require(try store.lastManualEntry())
        #expect(e.kind == "expense" && e.toHoldingID == nil && e.createdAt == nil)
    }

    @Test func oldExportWithoutKindDecodesAsExpense() throws {
        let json = #"{"id":"e","holdingID":"h","occurredAt":0,"description":"","amountMinor":5}"#
        let e = try JSONDecoder().decode(ManualEntry.self, from: Data(json.utf8))
        #expect(e.kind == "expense" && e.createdAt == nil)
    }

    @Test func incomeAddsToTheBalanceAndShowsAsIncome() throws {
        let s = try Store.inMemory()
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 10_000, at: date(1))
        try s.addManualEntry(from: cash.id, description: "", amountMinor: 4_000, categoryKey: "salary", kind: "income", at: date(5))
        #expect(try s.balance(of: cash.id, at: date(10)) == 14_000)
        let row = try #require(try rows(s).first)
        #expect(row.kind == .income && row.amountMinor == 4_000 && row.description.isEmpty)
    }

    @Test func transferMovesMoneyAndIsNeitherSpendingNorIncome() throws {
        let s = try Store.inMemory()
        let card = try s.addHolding(name: "Card", currency: "UAH", amountMinor: 50_000, kind: "card", at: date(1))
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 1_000, at: date(1))
        try s.addManualEntry(from: card.id, description: "", amountMinor: 20_000, categoryKey: nil, kind: "transfer", to: cash.id, at: date(5))
        #expect(try s.balance(of: card.id, at: date(10)) == 30_000)
        #expect(try s.balance(of: cash.id, at: date(10)) == 21_000)
        let o = try s.monthOverview(MonthKey(date(1), calendar: calendar), today: date(28), calendar: calendar)
        #expect(o.spentMinor == 0 && o.incomeMinor == 0)
        let row = try #require(try rows(s).first)
        #expect(row.kind == .transfer && row.toHoldingID == cash.id && row.source == "Card → Cash")
    }

    @Test func updatingKeepsWhenItWasTyped() throws {
        let s = try Store.inMemory()
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 0, at: date(1))
        let e = try s.addManualEntry(from: cash.id, description: "", amountMinor: 100, categoryKey: "groceries", at: date(2), createdAt: date(3))
        try s.updateManualEntry(e.id, from: cash.id, description: "", amountMinor: 200, categoryKey: "groceries", at: date(2))
        #expect(try s.lastManualEntry()?.createdAt == date(3))
    }

    @Test func deletingAHoldingDropsTransfersIntoIt() throws {
        let s = try Store.inMemory()
        let a = try s.addHolding(name: "A", currency: "UAH", amountMinor: 1_000, at: date(1))
        let b = try s.addHolding(name: "B", currency: "UAH", amountMinor: 0, at: date(1))
        try s.addManualEntry(from: a.id, description: "", amountMinor: 300, categoryKey: nil, kind: "transfer", to: b.id, at: date(2))
        try s.deleteHolding(b.id)
        #expect(try s.balance(of: a.id, at: date(10)) == 1_000)
    }

    @Test func firstPurchaseOnAHoldingCreatedAfterItCounts() throws {
        let s = try Store.inMemory()
        let typedAt = date(20)
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 0, at: typedAt)
        try s.addManualEntry(from: cash.id, description: "", amountMinor: 700, categoryKey: "groceries", at: date(18), createdAt: typedAt + 5)
        #expect(try s.balance(of: cash.id, at: date(25)) == -700)
    }

    @Test func emptyDescriptionsAreSkippedByMerchantFeatures() throws {
        let s = try Store.inMemory()
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 0, at: date(1))
        for d in 2...6 { try s.addManualEntry(from: cash.id, description: "", amountMinor: 100, categoryKey: "groceries", at: date(d)) }
        #expect(try s.frequentSpending().merchants.isEmpty)
        let month = MonthKey(date(1), calendar: calendar)
        let out = (1...3).flatMap { back in [OutRow(description: "", categoryKey: "groceries", amountMinor: -100, occurredAt: calendar.date(byAdding: .month, value: -back, to: date(10))!)] }
        #expect(findRecurring(out, month: month, today: date(28), calendar: calendar).isEmpty)
    }
}
