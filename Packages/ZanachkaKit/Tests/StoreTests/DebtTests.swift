import Domain
import Foundation
import SQLiteData
import Testing

@testable import Store

private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

private var kyiv: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    return c
}

private func transfer(_ statement: String, amount: Int, at: Date = t0) -> BankTransaction {
    BankTransaction(
        id: StableID.transaction(account: "fake-acc", statement: statement), accountID: StableID.account("fake-acc"),
        occurredAt: at, description: "Transfer to Ostap", mcc: 4829, amountMinor: amount, currency: "UAH")
}

@Suite struct DebtTests {
    @Test func migrationKeepsExistingRowsAndAddsDebts() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v10")
        let row = transfer("s1", amount: -100_000)
        try queue.write { db in
            try BankTransaction.insert { row }.execute(db)
            try db.execute(sql: #"INSERT INTO "categoryDecisions" ("id", "transactionID", "categoryKey") VALUES ('d1', ?, 'gifts')"#, arguments: [row.id])
        }
        #expect(throws: (any Error).self) { try queue.read { try Debt.all.fetchAll($0) } }

        let store = try Store(database: queue)
        #expect(try store.transactions() == [row])
        #expect(try store.category(for: row.id)?.categoryKey == "gifts")
        let counter = { try queue.read { try Int.fetchOne($0, sql: #"SELECT "value" FROM "changeCounter""#) ?? 0 } }
        let before = try counter()
        let debt = try store.addDebt(.iOwe, name: "Ostap", amountMinor: 300_000, currency: "UAH", dueDay: nil, at: t0)
        try store.markRepayment(row.id, debtID: debt.id)
        #expect(try counter() > before)
        #expect(try store.debts(today: t0).iOwe.first?.repaidMinor == 100_000)
    }

    @Test func idsAreHashes() throws {
        let store = try Store.inMemory()
        let row = transfer("s1", amount: -100)
        try store.save(transactions: [row])
        let debt = try store.addDebt(.iOwe, name: "Ostap", amountMinor: 300, currency: "UAH", dueDay: nil, at: t0)
        let typed = try store.addRepayment(to: debt.id, amountMinor: 50, at: t0)
        try store.markRepayment(row.id, debtID: debt.id)
        let ids = try store.database.read { try DebtRepayment.all.fetchAll($0).map(\.id) }
        for id in [debt.id, typed.id] + ids { #expect(id.count == 64 && id.allSatisfy(\.isHexDigit)) }
        #expect(ids.contains(StableID.hash("repayment\n\(row.id)")))
    }

    @Test func markedRepaymentIsNeitherSpendingNorIncomeAndReducesTheDebt() throws {
        let store = try Store.inMemory()
        let out = transfer("s1", amount: -100_000)
        try store.save(transactions: [out])
        let month = MonthKey(t0, calendar: kyiv)
        #expect(try store.monthOverview(month, today: t0, calendar: kyiv).spentMinor == 100_000)

        let debt = try store.addDebt(.iOwe, name: "Ostap", amountMinor: 300_000, currency: "UAH", dueDay: nil, at: t0)
        try store.markRepayment(out.id, debtID: debt.id)
        let overview = try store.monthOverview(month, today: t0, calendar: kyiv)
        let row = try #require(overview.days.first?.rows.first)
        #expect(overview.spentMinor == 0 && overview.review.isEmpty)
        #expect(row.kind == .transfer && row.debtID == debt.id)
        let item = try #require(try store.debts(today: t0, calendar: kyiv).iOwe.first)
        #expect(item.remainingMinor == 200_000 && item.repayments.map(\.fromBank) == [true])

        try store.markRepayment(out.id, debtID: nil)
        #expect(try store.monthOverview(month, today: t0, calendar: kyiv).spentMinor == 100_000)
        #expect(try store.debts(today: t0, calendar: kyiv).iOwe.first?.repaidMinor == 0)
    }

    @Test func dollarDebtRepaidFromAHryvniaCardConvertsAtTheDaysRate() throws {
        let store = try Store.inMemory()
        let out = transfer("s1", amount: -415_000)
        try store.save(transactions: [out])
        let debt = try store.addDebt(.iOwe, name: "Ostap", amountMinor: 50_000, currency: "USD", dueDay: nil, at: t0)
        #expect(throws: DebtError.noRate) { try store.markRepayment(out.id, debtID: debt.id) }

        try store.save(rates: [NBURate(date: FX.nbuDate(t0), currency: "USD", rate: 41.5)])
        try store.markRepayment(out.id, debtID: debt.id)
        #expect(try store.debts(today: t0).iOwe.first?.repaidMinor == 10_000)
        try store.markRepayment(out.id, debtID: debt.id, amountMinor: 9_900)
        #expect(try store.debts(today: t0).iOwe.first?.repaidMinor == 9_900)
    }

    @Test func overviewSortsByDueFlagsOverdueAndNetsInHryvnias() throws {
        let store = try Store.inMemory()
        let today = DueDay.string(t0, calendar: kyiv)
        let later = DueDay.string(t0 + 86_400 * 10, calendar: kyiv)
        let past = DueDay.string(t0 - 86_400 * 3, calendar: kyiv)
        try store.save(rates: [NBURate(date: FX.nbuDate(t0), currency: "USD", rate: 40)])
        let undated = try store.addDebt(.iOwe, name: "Ostap", amountMinor: 100_000, currency: "UAH", dueDay: nil, at: t0)
        let soon = try store.addDebt(.iOwe, name: "Marta", amountMinor: 50_000, currency: "UAH", dueDay: later, at: t0 + 1)
        let dueToday = try store.addDebt(.iOwe, name: "Book club", amountMinor: 20_000, currency: "UAH", dueDay: today, at: t0 + 2)
        let late = try store.addDebt(.owedToMe, name: "Ivan", amountMinor: 10_000, currency: "USD", dueDay: past, at: t0)
        try store.addRepayment(to: late.id, amountMinor: 2_500, at: t0)

        var o = try store.debts(today: t0, calendar: kyiv)
        #expect(o.iOwe.map(\.id) == [dueToday.id, soon.id, undated.id])
        #expect(o.iOwe.allSatisfy { !$0.isOverdue })
        #expect(o.owedToMe.first?.isOverdue == true && o.owedToMe.first?.remainingMinor == 7_500)
        #expect(o.netMinor == 300_000 - 170_000)

        try store.setPaid(soon.id, true, at: t0)
        try store.addRepayment(to: dueToday.id, amountMinor: 20_000, at: t0)
        o = try store.debts(today: t0, calendar: kyiv)
        #expect(o.iOwe.map(\.id) == [undated.id])
        #expect(Set(o.paid.map(\.id)) == [soon.id, dueToday.id])
        #expect(o.netMinor == 300_000 - 100_000)

        try store.setPaid(soon.id, false)
        try store.deleteDebt(undated.id)
        #expect(try store.debts(today: t0, calendar: kyiv).iOwe.map(\.id) == [soon.id])
    }

    @Test func editingKeepsRepaymentsAndDeletingFreesMarkedRows() throws {
        let store = try Store.inMemory()
        let incoming = transfer("s1", amount: 40_000)
        try store.save(transactions: [incoming])
        let debt = try store.addDebt(.owedToMe, name: "Ivan", amountMinor: 50_000, currency: "UAH", dueDay: nil, at: t0)
        try store.markRepayment(incoming.id, debtID: debt.id)
        try store.updateDebt(debt.id, direction: .owedToMe, name: "Ivan P.", amountMinor: 60_000, currency: "UAH", dueDay: "2026-12-24")
        let item = try #require(try store.debts(today: t0).owedToMe.first)
        #expect(item.name == "Ivan P." && item.remainingMinor == 20_000 && item.dueDay == "2026-12-24")

        try store.deleteDebt(debt.id)
        let month = MonthKey(t0, calendar: kyiv)
        #expect(try store.monthOverview(month, today: t0, calendar: kyiv).incomeMinor == 40_000)
    }

    @Test func pruningHoldsRepaymentsAndRemovingTheRowDropsIt() throws {
        let store = try Store.inMemory()
        let out = transfer("s1", amount: -100)
        try store.save(transactions: [out])
        let debt = try store.addDebt(.iOwe, name: "Ostap", amountMinor: 300, currency: "UAH", dueDay: nil, at: t0)
        try store.markRepayment(out.id, debtID: debt.id)
        try store.deleteTransactions(account: StableID.account("fake-acc"), after: t0 - 60, through: t0 + 60, keeping: [])
        #expect(try store.vanishedPayments().map(\.id) == [out.id])

        try store.removeVanished(out.id)
        #expect(try store.debts(today: t0).iOwe.first?.repaidMinor == 0)
    }

    @Test func exportCarriesDebtsAndRepayments() throws {
        let store = try Store.inMemory()
        let debt = try store.addDebt(.iOwe, name: "Ostap", amountMinor: 300, currency: "UAH", dueDay: "2026-12-24", at: t0)
        try store.addRepayment(to: debt.id, amountMinor: 100, at: t0)
        let file = try store.exportFile(at: t0)
        #expect(file.debts == [debt] && file.debtRepayments?.count == 1)
        #expect(try ExportFile.decode(file.json()) == file)
    }

    @Test func dueDayIsTheSameCalendarDay() throws {
        let date = try #require(DueDay.date("2026-12-24", calendar: kyiv))
        #expect(DueDay.string(date, calendar: kyiv) == "2026-12-24")
        #expect(DueDay.date("soon") == nil)
    }

    @Test func lentMoneyMakesTheRowATransferAndUnlinkingOrDeletingRestoresIt() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v16")
        try migrate(queue)
        let store = try Store(database: queue)
        #expect(try queue.read { try String.fetchAll($0, sql: #"SELECT "name" FROM pragma_table_info('debts')"#) }.contains("sourceTransactionID"))
        let out = transfer("s1", amount: -50_000)
        let incoming = BankTransaction(
            id: StableID.transaction(account: "fake-acc", statement: "s2"), accountID: StableID.account("fake-acc"),
            occurredAt: t0.addingTimeInterval(60), description: "From Ira", amountMinor: 20_000, currency: "UAH")
        try store.save(transactions: [out, incoming])
        let month = MonthKey(t0, calendar: kyiv)
        let rows = { try store.monthOverview(month, today: t0, calendar: kyiv) }
        #expect(try rows().spentMinor == 50_000)

        let lent = try store.addDebt(.owedToMe, name: "Ostap", amountMinor: 50_000, currency: "UAH", dueDay: nil, at: t0, sourceTransactionID: out.id)
        let borrowed = try store.addDebt(.iOwe, name: "Ira", amountMinor: 20_000, currency: "UAH", dueDay: nil, at: t0, sourceTransactionID: incoming.id)
        var overview = try rows()
        let all = overview.days.flatMap(\.rows)
        #expect(overview.spentMinor == 0 && overview.review.isEmpty)
        #expect(all.allSatisfy { $0.kind == .transfer })
        #expect(all.first { $0.id == out.id }?.loanDebtID == lent.id && all.first { $0.id == incoming.id }?.loanDebtID == borrowed.id)
        let debts = try store.debts(today: t0, calendar: kyiv)
        #expect(debts.owedToMe.first?.amountMinor == 50_000 && debts.iOwe.first?.amountMinor == 20_000)
        #expect(try store.loan(for: out.id)?.id == lent.id)

        try store.setLoanSource(lent.id, to: nil)
        overview = try rows()
        #expect(overview.spentMinor == 50_000 && overview.days.flatMap(\.rows).allSatisfy { $0.loanDebtID != lent.id })
        try store.setLoanSource(lent.id, to: out.id)
        #expect(try rows().spentMinor == 0)
        try store.deleteDebt(lent.id)
        #expect(try rows().spentMinor == 50_000)
    }
}
