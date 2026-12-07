import Domain
import Foundation
import SQLiteData
import Testing

@testable import Store

@Suite struct BudgetTests {
    let month = MonthKey(year: 2026, month: 11)
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return c
    }()

    func date(_ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: 12))! }

    func store() throws -> Store {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a")])
        try s.save(transactions: [
            BankTransaction(id: "t1", accountID: "a", occurredAt: date(1), description: "Green Basket", amountMinor: -70_000, currency: "UAH"),
            BankTransaction(id: "t2", accountID: "a", occurredAt: date(2), description: "Coffee Lab", amountMinor: -30_000, currency: "UAH"),
        ])
        try s.setCategory("groceries", for: "t1", at: date(1))
        return s
    }

    @Test func migrationKeepsExistingRowsAndAddsBudgets() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v13")
        try queue.write { db in
            try db.execute(sql: #"INSERT INTO "customCategories" ("id", "name") VALUES ('c1', 'Coffee')"#)
            try db.execute(sql: #"INSERT INTO "categoryRules" ("id", "merchant", "categoryKey") VALUES ('r1', 'Coffee Lab', 'custom.c1')"#)
        }
        #expect(throws: (any Error).self) { try queue.read { try Budget.all.fetchAll($0) } }

        let store = try Store(database: queue)
        #expect(try store.customCategories().map(\.name) == ["Coffee"])
        #expect(try store.rules().map(\.categoryKey) == ["custom.c1"])
        try store.setBudget(200_000, for: "custom.c1", at: date(1))
        #expect(try store.budgets().map(\.categoryKey) == ["custom.c1"])
    }

    @Test func oneRecordPerCategoryWithAHashedID() throws {
        let s = try Store.inMemory()
        try s.setBudget(100_000, for: "groceries", at: date(1))
        try s.setBudget(150_000, for: "groceries", at: date(2))
        try s.setBudget(900_000, for: nil, at: date(2))
        let all = try s.budgets()
        #expect(all.map(\.categoryKey) == ["groceries", Budget.total])
        #expect(all[0].amountMinor == 150_000 && all[0].currency == "UAH")
        #expect(all[0].id == Budget.id(for: "groceries"))
        #expect(all[0].id.count == 64 && all[0].id.allSatisfy(\.isHexDigit) && !all[0].id.contains("groceries"))

        try s.setBudget(nil, for: "groceries")
        try s.setBudget(0, for: nil)
        #expect(try s.budgets().isEmpty)
    }

    @Test func overviewCarriesBudgetsOnRowsAndForTheMonth() throws {
        let s = try store()
        try s.setBudget(80_000, for: "groceries")
        try s.setBudget(90_000, for: nil)
        try s.setBudget(50_000, for: "pets")
        let o = try s.monthOverview(month, today: date(30), calendar: calendar)
        #expect(o.categories.first { $0.key == "groceries" }?.budgetMinor == 80_000)
        #expect(o.categories.first { $0.key == "other" }?.budgetMinor == nil)
        #expect(o.totalBudget == BudgetUse(key: nil, spentMinor: 100_000, budgetMinor: 90_000))
        #expect(o.budgets.map(\.key) == [nil, "groceries", "pets"])
        #expect(o.budgets.first { $0.key == "groceries" }?.level == .near)
        #expect(o.budgets.first { $0.key == "pets" }?.spentMinor == 0)
        #expect(o.recap.map(\.id).prefix(2) == ["budget", "budget.groceries"])
        #expect(try s.categoryDetail("groceries", month: month, calendar: calendar).budgetMinor == 80_000)
    }

    @Test func worksForCustomCategoriesAndGoesWithThem() throws {
        let s = try store()
        let c = try s.addCustomCategory(name: "Coffee", symbol: "cup.and.saucer.fill", family: "lifestyle", at: date(1))
        try s.setCategory(c.key, for: "t2", at: date(2))
        try s.setBudget(25_000, for: c.key)
        let o = try s.monthOverview(month, today: date(30), calendar: calendar)
        #expect(o.categories.first { $0.key == c.key }?.budgetMinor == 25_000)
        #expect(o.budgets.first { $0.key == c.key }?.level == .reached)

        try s.deleteCustomCategory(c.id)
        #expect(try s.budgets().isEmpty)
        #expect(try s.database.read { try Budget.all.fetchCount($0) } == 0)
    }

    @Test func budgetOfACategoryDeletedElsewhereIsLeftOut() throws {
        let s = try store()
        try s.database.write { db in
            try Budget.insert { Budget(id: Budget.id(for: "custom.gone"), categoryKey: "custom.gone", amountMinor: 10_000) }.execute(db)
        }
        #expect(try s.budgets().isEmpty)
        #expect(try s.monthOverview(month, calendar: calendar).budgets.isEmpty)
    }

    @Test func exportCarriesBudgets() throws {
        let s = try store()
        try s.setBudget(80_000, for: "groceries", at: date(3))
        #expect(try s.exportFile().budgets?.map(\.amountMinor) == [80_000])
    }
}
