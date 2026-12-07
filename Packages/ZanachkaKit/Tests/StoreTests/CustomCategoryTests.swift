import Domain
import Foundation
import SQLiteData
import Testing

@testable import Store

@Suite struct CustomCategoryTests {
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
            BankTransaction(id: "t1", accountID: "a", occurredAt: date(1), description: "Coffee Lab", amountMinor: -10_000, currency: "UAH"),
            BankTransaction(id: "t2", accountID: "a", occurredAt: date(2), description: "Coffee Lab", amountMinor: -5_000, currency: "UAH"),
            BankTransaction(id: "t3", accountID: "a", occurredAt: date(3), description: "Bean Bar", amountMinor: -2_000, currency: "UAH"),
        ])
        return s
    }

    func spent(_ s: Store) throws -> [String: Int] {
        Dictionary(uniqueKeysWithValues: try s.monthOverview(month, calendar: calendar).categories.map { ($0.key, $0.spentMinor) })
    }

    @Test func migrationKeepsExistingRowsAndAddsCustomCategories() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v12")
        try queue.write { db in
            try db.execute(sql: #"INSERT INTO "categoryRules" ("id", "merchant", "categoryKey") VALUES ('r1', 'Coffee Lab', 'eatingOut')"#)
            try db.execute(sql: #"INSERT INTO "investments" ("id", "name") VALUES ('i1', 'Deposit')"#)
        }
        #expect(throws: (any Error).self) { try queue.read { try CustomCategory.all.fetchAll($0) } }

        let store = try Store(database: queue)
        #expect(try store.rules().map(\.categoryKey) == ["eatingOut"])
        #expect(try store.exportFile().investments?.map(\.id) == ["i1"])
        let c = try store.addCustomCategory(name: " Coffee ", symbol: "cup.and.saucer.fill", family: "lifestyle", at: date(1))
        #expect(try store.customCategories() == [c])
        #expect(c.name == "Coffee")
    }

    @Test func keyNeverMeetsABuiltInOneAndIdIsAHash() throws {
        let c = try Store.inMemory().addCustomCategory(name: "Groceries", symbol: "cart.fill", family: "essentials")
        #expect(c.id.count == 64 && c.id.allSatisfy(\.isHexDigit))
        #expect(c.key == "custom." + c.id)
        #expect(BuiltInCategory.types[c.key] == nil)
        #expect(BuiltInCategory.types.keys.allSatisfy { !CustomCategories.isCustom($0) })
        #expect(CustomCategories.id(key: c.key) == c.id)
    }

    @Test func rowsSortedIntoItCountAsSpendingThere() throws {
        let s = try store()
        let c = try s.addCustomCategory(name: "Coffee", symbol: "cup.and.saucer.fill", family: "lifestyle")
        try s.setCategory(c.key, for: "t1", at: Date(timeIntervalSince1970: 1))
        try s.addRule(merchant: "Bean Bar", sign: .outgoing, categoryKey: c.key)
        try s.addManualEntry(from: try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 50_000).id, description: "Espresso",
                             amountMinor: 3_000, categoryKey: c.key, at: date(4))

        #expect(try spent(s)[c.key] == 15_000)
        let review = try s.monthOverview(month, calendar: calendar).review
        #expect(review.first { $0.id == "t2" }?.remembered == c.key)
        #expect(review.first { $0.id == "t2" }?.candidates.first == c.key)
        #expect(try s.recentChoices().first?.categoryKey == c.key)
        #expect(try s.categoryDetail(c.key, month: month, calendar: calendar).days.flatMap(\.rows).count == 3)
    }

    @Test func renameKeepsItsRows() throws {
        let s = try store()
        let c = try s.addCustomCategory(name: "Coffee", symbol: "cup.and.saucer.fill", family: "lifestyle")
        try s.setCategory(c.key, for: "t1")
        try s.updateCustomCategory(c.id, name: "Кава", symbol: "mug.fill", family: "essentials")

        #expect(try s.customCategories().map(\.info) == [CustomCategoryInfo(key: c.key, name: "Кава", symbol: "mug.fill", family: "essentials")])
        #expect(try spent(s)[c.key] == 10_000)
    }

    @Test func deleteMovesItsRowsToOther() throws {
        let s = try store()
        let c = try s.addCustomCategory(name: "Coffee", symbol: "cup.and.saucer.fill", family: "lifestyle")
        try s.setCategory(c.key, for: "t1", at: Date(timeIntervalSince1970: 1))
        try s.addRule(merchant: "Bean Bar", sign: .outgoing, categoryKey: c.key)
        let holding = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 50_000)
        try s.addManualEntry(from: holding.id, description: "Espresso", amountMinor: 3_000, categoryKey: c.key, at: date(4))
        try s.saveSuggestions([AISuggestion(transactionID: "t2", categoryKey: c.key, isWithdrawal: false)])

        try s.deleteCustomCategory(c.id, at: Date(timeIntervalSince1970: 2))

        #expect(try s.customCategories().isEmpty)
        #expect(try spent(s)[c.key] == nil)
        // t2 waits in Review, which counts as Other already.
        #expect(try spent(s)["other"] == 20_000)
        #expect(try s.category(for: "t1")?.categoryKey == "other")
        #expect(try s.categoryConflicts().isEmpty)
        #expect(try s.rules().map(\.categoryKey) == ["other"])
        #expect(try s.aiSuggestions().isEmpty)
    }

    @Test func aRowStillInACategoryDeletedElsewhereGoesToOther() throws {
        let s = try store()
        try s.setCategory("custom.gone", for: "t1")
        #expect(try spent(s)["custom.gone"] == nil)
        #expect(try spent(s)["other"] == 17_000)
        #expect(try s.recentChoices().isEmpty)
    }

    @Test func exportCarriesThemAndCSVNamesThem() throws {
        let s = try store()
        let c = try s.addCustomCategory(name: "Coffee", symbol: "cup.and.saucer.fill", family: "lifestyle", at: date(1))
        try s.setCategory(c.key, for: "t1", at: date(1))

        let file = try s.exportFile(at: date(5))
        #expect(file.customCategories == [c])
        #expect(try ExportFile.decode(file.json()) == file)
        let csv = try s.exportCSV()
        #expect(csv.contains(",Coffee,expense"))
        #expect(!csv.contains(c.key))
    }
}
