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
