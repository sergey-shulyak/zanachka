import Domain
import Foundation
import Store
import Testing

@Suite struct MerchantMemoryTests {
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
        let rows: [(String, String, Int)] = [
            ("i1", "IKEA", 1), ("i2", "IKEA", 2), ("i3", "IKEA", 3),
            ("u1", "Uber", 1), ("u2", "Uber", 2),
            ("n1", "Netflix", 1), ("n2", "Netflix", 2), ("s1", "Spotify", 2),
            ("z1", "Zara", 4), ("z2", "Zara", 5),
        ]
        try s.save(transactions: rows.map {
            BankTransaction(id: $0.0, accountID: "a", occurredAt: date($0.2), description: $0.1, amountMinor: -10_000, currency: "UAH")
        })
        try s.setCategory("household", for: "i1", at: Date(timeIntervalSince1970: 1))
        try s.setCategory("household", for: "i2", at: Date(timeIntervalSince1970: 2))
        try s.setCategory("transport", for: "u1", at: Date(timeIntervalSince1970: 3))
        try s.setCategory("entertainment", for: "n1", at: Date(timeIntervalSince1970: 4))
        return s
    }

    func review(_ s: Store) throws -> [String: MonthOverview.ReviewItem] {
        Dictionary(uniqueKeysWithValues: try s.monthOverview(month, calendar: calendar).review.map { ($0.id, $0) })
    }

    @Test func lastChoiceLeadsAndTwoAlikeOfferARule() throws {
        let r = try review(store())
        #expect(r["i3"]?.remembered == "household")
        #expect(r["i3"]?.candidates.first == "household")
        #expect(r["i3"]?.offersRule == true)
        #expect(r["u2"]?.remembered == "transport")
        #expect(r["u2"]?.offersRule == false)
        #expect(r["z1"]?.remembered == nil)
    }

    @Test func aDifferentLatestChoiceStartsOver() throws {
        let s = try store()
        try s.setCategory("shopping", for: "i2", at: Date(timeIntervalSince1970: 5))
        let r = try review(s)
        #expect(r["i3"]?.remembered == "shopping")
        #expect(r["i3"]?.offersRule == false)
    }

    @Test func memoryOutranksTheBrandMap() throws {
        let r = try review(store())
        #expect(r["n2"]?.remembered == "entertainment")
        #expect(r["s1"] == nil)
    }

    @Test func onlyMerchantsWithoutMemoryGoToTheModel() throws {
        let merchants = try store().merchantsToSuggest()
        #expect(merchants.map(\.description) == ["Zara"])
        #expect(merchants.first?.rowIDs == ["z2", "z1"])
    }

    @Test func recentChoicesAreTheLatestPerMerchant() throws {
        let choices = try store().recentChoices()
        #expect(choices.map(\.merchant) == ["Netflix", "Uber", "IKEA"])
        #expect(choices.map(\.categoryKey) == ["entertainment", "transport", "household"])
    }

    @Test func suggestionsGoWhenTheUserDecides() throws {
        let s = try store()
        try s.saveSuggestions([
            AISuggestion(transactionID: "z1", categoryKey: "clothing", isWithdrawal: false),
            AISuggestion(transactionID: "z2", categoryKey: "clothing", isWithdrawal: false),
        ])
        try s.setCategory("clothing", for: "z1")
        try s.markWithdrawal("z2", into: nil)
        #expect(try s.aiSuggestions().isEmpty)
    }

    @Test func clearingDropsEverySuggestion() throws {
        let s = try store()
        try s.saveSuggestions([AISuggestion(transactionID: "z1", categoryKey: nil, isWithdrawal: true)])
        try s.clearSuggestions()
        #expect(try s.aiSuggestions().isEmpty)
    }
}
