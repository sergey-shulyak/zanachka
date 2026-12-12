import Foundation
import GRDB
import Store
import Testing

@Suite struct ManualCardTests {
    @Test func migrationMakesExistingHoldingsCash() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v15")
        try queue.write { db in
            try db.execute(sql: #"INSERT INTO "holdings" ("id", "name", "currency") VALUES ('h1', 'Cash', 'UAH')"#)
        }
        let store = try Store(database: queue)
        #expect(try store.holdings().map(\.kind) == ["cash"])
    }

    @Test func manualCardCountsOnceInTheTotalAndListsWithCards() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "c", title: "Card", balanceMinor: 100_000)])
        _ = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 10_000)
        let card = try s.addHolding(name: "Revolut", currency: "UAH", amountMinor: 25_000, kind: "card")
        let o = try s.savingsOverview()
        #expect(o.totalMinor == 135_000)
        #expect(o.cards.map(\.name).last == "Revolut" && o.cards.last?.isManualCard == true)
        #expect(o.holdings.map(\.name) == ["Cash"])
        #expect(try s.holdings().contains { $0.id == card.id })
    }

    @Test func oldExportWithoutKindDecodesAsCash() throws {
        let json = #"{"id":"h","name":"Cash","currency":"UAH","createdAt":0}"#
        let h = try JSONDecoder().decode(Holding.self, from: Data(json.utf8))
        #expect(h.kind == "cash")
    }
}

@Suite struct CreditLimitTests {
    @Test func migrationAddsLimitColumnsWithDefaultZero() throws {
        let queue = try DatabaseQueue()
        try migrate(queue, upTo: "v18")
        try queue.write { db in
            try db.execute(sql: #"INSERT INTO "holdings" ("id", "name", "currency") VALUES ('h1', 'Cash', 'UAH')"#)
            try db.execute(sql: #"INSERT INTO "accounts" ("id") VALUES ('a1')"#)
        }
        let store = try Store(database: queue)
        #expect(try store.holdings().map(\.creditLimitMinor) == [0])
        #expect(try store.accounts().map(\.creditLimitMinor) == [0])
    }

    @Test func ownMoneyExcludesTheCreditLineAndCanBeNegative() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "c", title: "black", balanceMinor: 12_000_000, creditLimitMinor: 11_000_000)])
        _ = try s.addHolding(name: "Used", currency: "UAH", amountMinor: 500_000, kind: "card", creditLimitMinor: 1_000_000)
        let o = try s.savingsOverview()
        #expect(o.cards.first { $0.id == "c" }?.minor == 1_000_000)
        #expect(o.cards.first { $0.id == "c" }?.creditLimitMinor == 11_000_000)
        #expect(o.cards.last?.minor == -500_000)
        #expect(o.totalMinor == 500_000)
    }

    @Test func settingTheLimitOfAHolding() throws {
        let s = try Store.inMemory()
        let h = try s.addHolding(name: "Card", currency: "UAH", amountMinor: 300_000, kind: "card")
        try s.setCreditLimit(h.id, minor: 100_000)
        #expect(try s.savingsOverview().cards.first?.minor == 200_000)
        #expect(try s.holdingDetail(h.id)?.balanceMinor == 300_000)
    }

    @Test func exportRoundTripKeepsLimitsAndOldFilesDecodeAsZero() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a", title: "black", balanceMinor: 5, creditLimitMinor: 3)])
        _ = try s.addHolding(name: "C", currency: "UAH", amountMinor: 1, kind: "card", creditLimitMinor: 7)
        let file = try s.exportFile()
        let back = try ExportFile.decode(file.json())
        #expect(back.accounts.map(\.creditLimitMinor) == [3])
        #expect(back.holdings.map(\.creditLimitMinor) == [7])
        let old = #"{"id":"a","bank":"monobank","kind":"card","title":"t","currency":"UAH","maskedPans":"","balanceMinor":9}"#
        #expect(try JSONDecoder().decode(Account.self, from: Data(old.utf8)).creditLimitMinor == 0)
    }
}
