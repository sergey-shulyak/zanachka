import Domain
import Foundation
import SQLiteData
import Testing

@testable import Store

private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

@Suite struct InvestmentTests {
    @Test func hiddenInvestmentsLeaveTheListAndTheTotal() throws {
        let store = try Store.inMemory()
        _ = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 10_000, at: t0)
        try store.addInvestment(name: "Deposit", kind: .deposit, currency: "UAH", amountMinor: 50_000, at: t0)
        // No rate is stored for it, so it alone makes the total incomplete.
        try store.addInvestment(name: "Fund", kind: .other, currency: "USD", amountMinor: 700, at: t0)
        let all = try store.savingsOverview(at: t0)
        #expect(all.totalMinor == 60_000 && all.hasUncounted)
        let hidden = try store.savingsOverview(at: t0, investments: false)
        #expect(hidden.totalMinor == 10_000 && !hidden.hasUncounted)
        #expect(hidden.investments.isEmpty && hidden.investmentsMinor == 0)
        #expect(try store.investments().count == 2)
    }

    @Test func migrationKeepsExistingRowsAndAddsInvestments() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v11")
        try queue.write { db in
            try db.execute(sql: #"INSERT INTO "holdings" ("id", "name", "currency") VALUES ('h1', 'Cash ₴', 'UAH')"#)
            try db.execute(sql: #"INSERT INTO "holdingValues" ("id", "holdingID", "amountMinor", "recordedAt") VALUES ('v1', 'h1', 10000, '2026-09-01 00:00:00.000')"#)
            try db.execute(sql: #"INSERT INTO "debts" ("id", "name", "amountMinor") VALUES ('d1', 'Ostap', 5000)"#)
        }
        #expect(throws: (any Error).self) { try queue.read { try Investment.all.fetchAll($0) } }

        let store = try Store(database: queue)
        #expect(try store.holdings().map(\.id) == ["h1"])
        #expect(try store.debts(today: t0).iOwe.map(\.id) == ["d1"])
        try store.addInvestment(name: "Deposit", kind: .deposit, currency: "UAH", amountMinor: 50_000, at: t0)
        let o = try store.savingsOverview(at: t0)
        #expect(o.holdings.first?.minor == 10_000)
        #expect(o.investments.map(\.minor) == [50_000])
        #expect(o.totalMinor == 60_000)
    }

    @Test func totalCountsInvestmentsAsTheirOwnLine() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "c", title: "Card", balanceMinor: 100_000)])
        try s.save(rates: [NBURate(date: FX.nbuDate(t0), currency: "USD", rate: 40)])
        try s.addInvestment(name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 200_000, at: t0)
        try s.addInvestment(name: "ETF", kind: .stocks, currency: "USD", amountMinor: 1_000, at: t0)
        try s.addInvestment(name: "Other", kind: .other, currency: "EUR", amountMinor: 1_000, at: t0)

        let o = try s.savingsOverview(at: t0)
        #expect(o.investmentsMinor == 240_000)
        #expect(o.totalMinor == 340_000)
        #expect(o.hasUncounted)
        #expect(o.investments.map(\.investmentKind) == [.bonds, .stocks, .other])
        #expect(o.holdings.isEmpty)
    }

    @Test func typedValueHoldsUntilTheNextAndKeepsHistory() throws {
        let s = try Store.inMemory()
        let i = try s.addInvestment(name: "Deposit", kind: .deposit, currency: "UAH", amountMinor: 100_000, at: t0)
        try s.recordInvestmentValue(of: i.id, amountMinor: 104_000, at: t0.addingTimeInterval(86_400 * 30))

        #expect(try s.investmentDetail(i.id, at: t0.addingTimeInterval(86_400))?.valueMinor == 100_000)
        let d = try #require(try s.investmentDetail(i.id, at: t0.addingTimeInterval(86_400 * 60)))
        #expect(d.valueMinor == 104_000)
        #expect(d.history.map(\.minor) == [104_000, 100_000])
    }

    @Test func idsAreHashesAndExportCarriesBothTables() throws {
        let s = try Store.inMemory()
        let i = try s.addInvestment(name: "Deposit", kind: .deposit, currency: "UAH", amountMinor: 100_000, at: t0)
        try s.recordInvestmentValue(of: i.id, amountMinor: 101_000, at: t0.addingTimeInterval(60))

        let file = try s.exportFile(at: t0)
        let ids = [i.id] + (file.investmentValues ?? []).map(\.id)
        for id in ids { #expect(id.count == 64 && id.allSatisfy(\.isHexDigit)) }
        #expect(file.investments == [i])
        #expect(file.investmentValues?.map(\.amountMinor) == [100_000, 101_000])
        #expect(try ExportFile.decode(file.json()) == file)
    }

    @Test func renameAndDeleteInvestment() throws {
        let s = try Store.inMemory()
        let i = try s.addInvestment(name: "Deposit", kind: .deposit, currency: "UAH", amountMinor: 50_000, at: t0)
        try s.recordInvestmentValue(of: i.id, amountMinor: 51_000, at: t0.addingTimeInterval(60))
        try s.renameInvestment(i.id, to: "Bank deposit")
        #expect(try s.investmentDetail(i.id, at: t0.addingTimeInterval(120))?.investment.name == "Bank deposit")
        try s.deleteInvestment(i.id)
        #expect(try s.investmentDetail(i.id) == nil)
        #expect(try s.exportFile().investmentValues == [])
        #expect(try s.savingsOverview(at: t0).investments.isEmpty)
    }

    @Test func deletingAHoldingTakesItsEntriesAndUnmarksWithdrawals() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a")])
        try s.save(transactions: [
            BankTransaction(id: "w", accountID: "a", occurredAt: t0, description: "ATM", amountMinor: -100_000, currency: "UAH")
        ])
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 10_000, at: t0)
        let other = try s.addHolding(name: "Other", currency: "UAH", amountMinor: 0, at: t0)
        try s.addManualEntry(from: cash.id, description: "Coffee", amountMinor: 500, categoryKey: "cafes", at: t0)
        try s.addManualEntry(from: other.id, description: "Bread", amountMinor: 300, categoryKey: "groceries", at: t0)
        try s.markWithdrawal("w", into: cash.id, at: t0)
        #expect(try s.holdingUsage(cash.id) == .init(entries: 1, withdrawals: 1))
        #expect(try s.holdingUsage(other.id) == .init(entries: 1, withdrawals: 0))

        try s.renameHolding(cash.id, to: "Cash ₴")
        #expect(try s.holdingDetail(cash.id)?.holding.name == "Cash ₴")

        try s.deleteHolding(cash.id, at: t0.addingTimeInterval(60))
        #expect(try s.holdings().map(\.id) == [other.id])
        let rows = try s.classifiedRows()
        #expect(rows.filter(\.row.isManual).map(\.row.description) == ["Bread"])
        let bank = try #require(rows.first { $0.row.id == "w" })
        #expect(bank.row.holdingID == nil)
        #expect(bank.kind != .transfer)
        #expect(try s.withdrawalConflicts().isEmpty)
        #expect(try s.exportFile().holdingValues.allSatisfy { $0.holdingID == other.id })
    }
}
