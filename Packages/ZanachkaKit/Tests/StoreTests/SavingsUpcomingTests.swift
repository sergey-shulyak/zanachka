import Domain
import Foundation
import Store
import Testing

@Suite struct SavingsUpcomingTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return c
    }()

    func date(_ d: Int, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: d, hour: 12))!
    }

    @Test func ratesSectionListsHeldCurrenciesAtTheRateInEffect() throws {
        let s = try Store.inMemory()
        try s.save(rates: [
            NBURate(date: "2026-11-04", currency: "USD", rate: 41.2), NBURate(date: "2026-11-05", currency: "USD", rate: 41.5),
            NBURate(date: "2026-11-06", currency: "USD", rate: 41.9), NBURate(date: "2026-11-05", currency: "EUR", rate: 45.0),
        ])
        #expect(try s.savingsOverview(at: date(5)).rates.map(\.currency) == ["USD", "EUR"])
        _ = try s.addHolding(name: "Cash $", currency: "USD", amountMinor: 100, at: date(1))
        _ = try s.addHolding(name: "Tether", currency: "USDT", amountMinor: 100, at: date(1))
        let rates = try s.savingsOverview(at: date(5)).rates
        #expect(rates.map(\.currency) == ["USD"] && rates.first?.rate == 41.5 && rates.first?.date == "2026-11-05")
    }

    @Test func savingsTotalsUAHAndListsOthers() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [
            Account(id: "c", title: "Card", balanceMinor: 100_000),
            Account(id: "j", kind: "jar", title: "Trip", balanceMinor: 50_000),
        ])
        let cash = try s.addHolding(name: "Cash $", currency: "USD", amountMinor: 20_000, at: date(1))
        let hryvnia = try s.addHolding(name: "Cash ₴", currency: "UAH", amountMinor: 10_000, at: date(1))
        try s.addManualEntry(from: hryvnia.id, description: "Market", amountMinor: 3_000, categoryKey: "groceries", at: date(2))

        let o = try s.savingsOverview(at: date(5))
        #expect(o.totalMinor == 157_000)
        #expect(o.hasUncounted)
        #expect(o.jars.map(\.name) == ["Trip"])
        #expect(o.holdings.first { $0.id == cash.id }?.minor == 20_000)
    }

    @Test func savingsCountsOnlyTheCardsTheUserChose() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [
            Account(id: "chosen", title: "black", balanceMinor: 100_000), Account(id: "left out", title: "white", balanceMinor: 70_000),
            Account(id: "j", kind: "jar", title: "Trip", balanceMinor: 50_000),
        ])
        let o = try s.savingsOverview(cards: ["chosen"])
        #expect(o.cards.map(\.id) == ["chosen"])
        #expect(o.totalMinor == 150_000)
    }

    @Test func monoCardsGetFriendlyNames() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [
            Account(id: "1", title: "black", currency: "UAH"), Account(id: "2", title: "black", currency: "USD"),
            Account(id: "3", title: "platinum"), Account(id: "4", title: "madeInUkraine"), Account(id: "5", title: "newKind"),
            Account(id: "6", bank: "other", title: "Savings account"),
        ])
        let cards = try s.savingsOverview().cards
        let names = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0.name) })
        #expect(names == [
            "1": "Mono Black UAH", "2": "Mono Black USD", "3": "Mono Platinum UAH", "4": "Mono Made in Ukraine UAH",
            "5": "Mono NewKind UAH", "6": "Savings account",
        ])
        #expect(cards.first { $0.id == "4" }?.cardType == "madeInUkraine")
        #expect(cards.first { $0.id == "6" }?.cardType == nil)
    }

    @Test func holdingDetailShowsHistoryNewestFirst() throws {
        let s = try Store.inMemory()
        let h = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 10_000, at: date(1))
        try s.recordValue(of: h.id, amountMinor: 15_000, at: date(3))
        let d = try #require(try s.holdingDetail(h.id, at: date(5)))
        #expect(d.balanceMinor == 15_000)
        #expect(d.history.map(\.minor) == [15_000, 10_000])
    }

    @Test func upcomingListsRecurringWithRemaining() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a")])
        try s.save(transactions: [8, 9, 10].map { m in
            BankTransaction(id: "net\(m)", accountID: "a", occurredAt: date(3, month: m), description: "Internet", amountMinor: -30_000, currency: "UAH")
        } + [
            BankTransaction(id: "gym9", accountID: "a", occurredAt: date(20, month: 9), description: "Gym", amountMinor: -90_000, currency: "UAH"),
            BankTransaction(id: "gym10", accountID: "a", occurredAt: date(20, month: 10), description: "Gym", amountMinor: -90_000, currency: "UAH"),
            BankTransaction(id: "net11", accountID: "a", occurredAt: date(3), description: "Internet", amountMinor: -30_000, currency: "UAH"),
        ])
        let o = try s.upcoming(MonthKey(year: 2026, month: 11), today: date(10), calendar: calendar)
        #expect(o.items.map(\.description) == ["Internet", "Gym"])
        #expect(o.items.map(\.status) == [.paid, .due])
        #expect(o.remainingMinor == 90_000)
    }
}
