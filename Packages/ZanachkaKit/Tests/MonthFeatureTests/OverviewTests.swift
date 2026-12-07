import Domain
import Foundation
@testable import MonthFeature
import Store
import Testing

@MainActor @Suite struct OverviewTests {
    @Test func latestPaymentsAreTheFiveNewestAcrossDays() async throws {
        let calendar = Calendar.current
        let now = MonthKey(Date(), calendar: calendar)
        let store = try Store.inMemory()
        try store.save(accounts: [Account(id: "a")])
        // Seven payments over four days of this month, two on the 1st and 2nd.
        let times = [(1, 9), (1, 18), (2, 9), (2, 18), (3, 12), (4, 12), (5, 12)]
        try store.save(transactions: times.enumerated().map { i, t in
            let date = calendar.date(from: DateComponents(year: now.year, month: now.month, day: t.0, hour: t.1))!
            return BankTransaction(id: "\(i)", accountID: "a", occurredAt: date, description: "Shop \(i)", mcc: 5411, amountMinor: -1_000, currency: "UAH")
        })
        let model = MonthModel(store: store)
        await model.reload()
        let overview = try #require(model.overview)
        #expect(overview.paymentCount == 7)
        #expect(overview.latest.map(\.id) == ["6", "5", "4", "3", "2"])
    }
}
