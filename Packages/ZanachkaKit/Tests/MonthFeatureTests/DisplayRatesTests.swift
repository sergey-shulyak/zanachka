import Domain
import Foundation
@testable import MonthFeature
import Store
import Synchronization
import Testing

@MainActor @Suite struct DisplayRatesTests {
    let calendar = Calendar.current

    /// One payment in this month and one in the last; no rates stored.
    func store() throws -> Store {
        let store = try Store.inMemory()
        try store.save(accounts: [Account(id: "a")])
        let now = MonthKey(Date(), calendar: calendar)
        try store.save(transactions: [now, now.shifted(-1)].enumerated().map { i, m in
            BankTransaction(
                id: "\(i)", accountID: "a", occurredAt: calendar.date(from: DateComponents(year: m.year, month: m.month, day: 1, hour: 12))!,
                description: "Shop", mcc: 5411, amountMinor: -41_500, currency: "UAH")
        })
        return store
    }

    var lastDay: String { DisplayCurrency.rateDay(MonthKey(Date(), calendar: calendar).shifted(-1), calendar: calendar) }
    var today: String { FX.nbuDate(Date()) }

    @Test func pastMonthUsesItsLastDayAndCurrentMonthTheLatestRate() async throws {
        let store = try store()
        try store.save(rates: [
            NBURate(date: lastDay, currency: "USD", rate: 40), NBURate(date: today, currency: "USD", rate: 42),
        ])
        let model = MonthModel(store: store)
        await model.reload()
        let now = MonthKey(Date(), calendar: calendar)
        #expect(model.rate(.usd, for: now.shifted(-1)) == 40)
        #expect(model.rate(.usd, for: now) == 42)
        #expect(model.rate(.eur, for: now) == nil)
        #expect(model.rate(.uah, for: now) == 1)
    }

    @Test func missingMonthEndsAreFetchedOncePerMonthWithSpending() async throws {
        let store = try store()
        let asked = Mutex<[String]>([])
        let model = MonthModel(store: store, loadRate: { currency, day in
            asked.withLock { $0.append("\(currency) \(day)") }
            try? store.save(rates: [NBURate(date: day, currency: "USD", rate: 41)])
        })
        await model.reload()
        await model.loadRates(for: .uah)
        #expect(asked.withLock { $0 }.isEmpty)
        await model.loadRates(for: .usd)
        #expect(Set(asked.withLock { $0 }) == ["USD \(lastDay)", "USD \(today)"])
        #expect(model.rate(.usd, for: MonthKey(Date(), calendar: calendar).shifted(-1)) == 41)
        await model.loadRates(for: .usd)
        #expect(asked.withLock { $0 }.count == 2)
    }

    @Test func pastMonthReplacesAnOlderStoredRateWithItsOwn() async throws {
        let store = try store()
        try store.save(rates: [NBURate(date: "2020-01-01", currency: "USD", rate: 24)])
        let model = MonthModel(store: store, loadRate: { currency, day in
            try? store.save(rates: [NBURate(date: day, currency: currency, rate: 41)])
        })
        await model.reload()
        await model.loadRates(for: .usd)
        #expect(model.rate(.usd, for: MonthKey(Date(), calendar: calendar).shifted(-1)) == 41)
    }

    @Test func noRateKeepsHryvnias() async throws {
        let model = MonthModel(store: try store(), loadRate: { _, _ in })
        await model.reload()
        await model.loadRates(for: .eur)
        let rate = model.rate(.eur, for: MonthKey(Date(), calendar: calendar))
        #expect(rate == nil)
        #expect(DisplayCurrency.eur.money(41_500, rate: rate) == Money(minor: 41_500, currency: "UAH"))
    }
}
