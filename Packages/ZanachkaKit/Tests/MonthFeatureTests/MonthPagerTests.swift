import Domain
import Foundation
@testable import MonthFeature
import Store
import Testing

@MainActor @Suite struct MonthPagerTests {
    let calendar = Calendar.current

    func day(in month: MonthKey) -> Date {
        calendar.date(from: DateComponents(year: month.year, month: month.month, day: 10, hour: 12))!
    }

    @Test func pagesRunFromTheOldestMonthToThisOneWithNeighboursReady() async throws {
        let now = MonthKey(Date(), calendar: calendar)
        let store = try Store.inMemory()
        try store.save(accounts: [Account(id: "a")])
        try store.save(transactions: [
            BankTransaction(id: "1", accountID: "a", occurredAt: day(in: now), description: "Shop A", mcc: 5411, amountMinor: -10_000, currency: "UAH"),
            BankTransaction(id: "2", accountID: "a", occurredAt: day(in: now.shifted(-1)), description: "Shop A", mcc: 5411, amountMinor: -4_000, currency: "UAH"),
            BankTransaction(id: "3", accountID: "a", occurredAt: day(in: now.shifted(-3)), description: "Shop A", mcc: 5411, amountMinor: -2_000, currency: "UAH"),
        ])
        let model = MonthModel(store: store)
        await model.reload()
        #expect(model.pageMonths == (-3...0).map(now.shifted))
        // The shown month and two before it; nothing after this month.
        #expect(Set(model.pages.keys) == [now, now.shifted(-1), now.shifted(-2)])
        #expect(model.pages[now.shifted(-1)]?.spentMinor == 4_000)
        #expect(model.pages[now.shifted(-2)]?.rosette.lobes.isEmpty == true)

        let prepared = try #require(model.pages[now.shifted(-1)])
        let showing = Task { await model.show(now.shifted(-1)) }
        await Task.yield()
        #expect(model.month == now.shifted(-1))
        #expect(model.rosette == prepared.rosette)
        await showing.value
        #expect(Set(model.pages.keys) == [now, now.shifted(-1), now.shifted(-2), now.shifted(-3)])
        #expect(model.overview?.spentMinor == 4_000)
    }
}
