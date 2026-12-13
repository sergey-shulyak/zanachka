import Domain
import Foundation
import SQLiteData
import Testing

@testable import Store

private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
private func day(_ n: Double) -> Date { t0.addingTimeInterval(n * 86_400) }

@Suite struct InvestmentMarkTests {
    func store(amount: Int = -50_000, currency: String = "UAH") throws -> Store {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a", title: "Card", balanceMinor: 0)])
        try s.save(transactions: [
            BankTransaction(id: "p", accountID: "a", occurredAt: day(2), description: "Broker", mcc: 6211, amountMinor: amount, currency: currency)
        ])
        return s
    }

    @Test func migrationV20KeepsMarksAndAddsInvestmentID() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v19")
        try queue.write { db in
            try db.execute(sql: #"INSERT INTO "withdrawalMarks" ("id", "transactionID", "holdingID", "decidedAt") VALUES ('m1', 'p', 'h1', '2026-09-01 00:00:00.000')"#)
        }
        let s = try Store(database: queue)
        let mark = try #require(try s.withdrawalMark(for: "p"))
        #expect(mark.holdingID == "h1" && mark.investmentID == nil)
    }

    @Test func markingMovesRowOutOfSpendingAndRaisesValue() throws {
        let s = try store()
        let inv = try s.addInvestment(name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 100_000, at: day(0))
        let key = MonthKey(day(2), calendar: .current)
        let before = try s.monthOverview(key, calendar: .current)
        try s.markInvestment("p", into: inv.id, at: day(3))
        #expect(try s.investmentDetail(inv.id, at: day(5))?.valueMinor == 150_000)
        #expect(try s.savingsOverview(at: day(5)).investments.map(\.minor) == [150_000])
        let row = try #require(try s.classifiedRows().first { $0.row.id == "p" })
        #expect(row.row.kind == .transfer && row.row.investmentID == inv.id && row.row.holdingID == nil)
        #expect(before.spentMinor == 50_000)
        #expect(try s.monthOverview(key, calendar: .current).spentMinor == 0)
        #expect(try s.investmentUsage(inv.id).payments == 1)
    }

    @Test func convertsAtTheRateOfTheDay() throws {
        let s = try store(amount: -4_000_00)
        try s.save(rates: [NBURate(date: FX.nbuDate(day(2)), currency: "USD", rate: 40)])
        let inv = try s.addInvestment(name: "ETF", kind: .stocks, currency: "USD", amountMinor: 1_000, at: day(0))
        try s.markInvestment("p", into: inv.id, at: day(3))
        #expect(try s.investmentDetail(inv.id, at: day(5))?.valueMinor == 1_000 + 10_000)
    }

    @Test func detailListsPaymentsThatAddUpToTheValue() throws {
        let s = try store()
        try s.save(transactions: [
            BankTransaction(id: "q", accountID: "a", occurredAt: day(6), description: "Broker 2", amountMinor: -4_000_00, currency: "UAH"),
            BankTransaction(id: "r", accountID: "a", occurredAt: day(7), description: "Broker 3", amountMinor: -10_00, currency: "EUR"),
        ])
        try s.save(rates: [NBURate(date: FX.nbuDate(day(2)), currency: "USD", rate: 40)])
        let inv = try s.addInvestment(name: "ETF", kind: .stocks, currency: "USD", amountMinor: 1_000, at: day(0))
        try s.markInvestment("p", into: inv.id, at: day(3))
        try s.recordInvestmentValue(of: inv.id, amountMinor: 5_000, at: day(4))
        try s.markInvestment("q", into: inv.id, at: day(8))
        try s.markInvestment("r", into: inv.id, at: day(8))

        let d = try #require(try s.investmentDetail(inv.id, at: day(9)))
        #expect(d.payments.map(\.id) == ["r", "q", "p"])
        #expect(d.payments.map(\.counts) == [true, true, false])
        #expect(d.payments.map(\.minor) == [nil, 10_000, 1_250])
        #expect(d.payments[2].paidMinor == 50_000 && d.payments[2].paidCurrency == "UAH")
        #expect(d.valueMinor == 5_000 + d.payments.filter(\.counts).compactMap(\.minor).reduce(0, +))

        try s.markWithdrawal("q", into: nil, at: day(9))
        #expect(try s.investmentDetail(inv.id, at: day(10))?.payments.map(\.id) == ["r", "p"])
    }

    @Test func unmarkPutsRowBackAndDropsValue() throws {
        let s = try store()
        let inv = try s.addInvestment(name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 100_000, at: day(0))
        try s.markInvestment("p", into: inv.id, at: day(3))
        try s.markWithdrawal("p", into: nil, at: day(4))
        #expect(try s.investmentDetail(inv.id, at: day(5))?.valueMinor == 100_000)
        let row = try #require(try s.classifiedRows().first { $0.row.id == "p" })
        #expect(row.row.investmentID == nil && row.kind != .transfer)
    }

    @Test func remarkingFromHoldingToInvestmentMovesTheMoney() throws {
        let s = try store()
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 0, at: day(0))
        let inv = try s.addInvestment(name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 0, at: day(0))
        try s.markWithdrawal("p", into: cash.id, at: day(3))
        #expect(try s.balance(of: cash.id, at: day(5)) == 50_000)
        try s.markInvestment("p", into: inv.id, at: day(4))
        #expect(try s.balance(of: cash.id, at: day(5)) == 0)
        #expect(try s.investmentDetail(inv.id, at: day(5))?.valueMinor == 50_000)
        let row = try #require(try s.classifiedRows().first { $0.row.id == "p" })
        #expect(row.row.holdingID == nil && row.row.investmentID == inv.id)
        #expect(try s.withdrawalConflicts().isEmpty)
    }

    @Test func deletingTheInvestmentPutsRowsBackToSpending() throws {
        let s = try store()
        let inv = try s.addInvestment(name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 0, at: day(0))
        try s.markInvestment("p", into: inv.id, at: day(3))
        try s.deleteInvestment(inv.id, at: day(4))
        let row = try #require(try s.classifiedRows().first { $0.row.id == "p" })
        #expect(row.row.investmentID == nil && row.kind != .transfer)
        #expect(try s.withdrawalConflicts().isEmpty)
    }

    @Test func laterTypedValueReplacesEarlierPayments() throws {
        let s = try store()
        let inv = try s.addInvestment(name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 100_000, at: day(0))
        try s.markInvestment("p", into: inv.id, at: day(3))
        try s.recordInvestmentValue(of: inv.id, amountMinor: 170_000, at: day(4))
        #expect(try s.investmentDetail(inv.id, at: day(5))?.valueMinor == 170_000)
        // An investment added after the payment: marking moves the money in on top of its typed start.
        let late = try s.addInvestment(name: "Late", kind: .other, currency: "UAH", amountMinor: 80_000, at: day(6))
        try s.markInvestment("p", into: late.id, at: day(7))
        #expect(try s.investmentDetail(late.id, at: day(8))?.valueMinor == 130_000)
    }

    @Test func exportCarriesMarkAndOlderFilesStillDecode() throws {
        let s = try store()
        let inv = try s.addInvestment(name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 0, at: day(0))
        try s.markInvestment("p", into: inv.id, at: day(3))
        let file = try s.exportFile()
        #expect(file.withdrawalMarks.contains { $0.investmentID == inv.id })
        let json = #"{"id":"m","transactionID":"p","holdingID":"h","decidedAt":0}"#
        let old = try JSONDecoder().decode(WithdrawalMark.self, from: Data(json.utf8))
        #expect(old.investmentID == nil && old.holdingID == "h")
    }
}
