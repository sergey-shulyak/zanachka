import Domain
import Foundation
import Store
import Testing

@Suite struct RecurringMarkTests {
    let month = MonthKey(year: 2026, month: 11)
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return c
    }()

    func date(_ d: Int, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: d, hour: 12))!
    }

    func store() throws -> Store {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a")])
        try s.save(transactions: [8, 9, 10].map { m in
            BankTransaction(id: "net\(m)", accountID: "a", occurredAt: date(3, month: m), description: "Internet", amountMinor: -30_000, currency: "UAH")
        } + [9, 10].map { m in
            BankTransaction(id: "gym\(m)", accountID: "a", occurredAt: date(20, month: m), description: "Gym", amountMinor: -90_000, currency: "UAH")
        })
        return s
    }

    @Test func notARegularPaymentLeavesUpcomingAndTheRecap() throws {
        let s = try store()
        try s.save(transactions: [
            BankTransaction(id: "coffee", accountID: "a", occurredAt: date(4), description: "Coffee", amountMinor: -5_000, currency: "UAH")
        ])
        try s.ignoreRecurring("gym")
        let o = try s.upcoming(month, today: date(10), calendar: calendar)
        #expect(o.items.map(\.description) == ["Internet"])
        #expect(o.remainingMinor == 30_000)
        let due = try s.monthOverview(month, today: date(10), calendar: calendar).recap.compactMap { item -> Int? in
            if case .due(_, let minor) = item.kind { minor } else { nil }
        }
        #expect(due == [30_000])
    }

    @Test func markedPaidOrNotPaidWinsForThatMonthOnly() throws {
        let s = try store()
        try s.markRecurring("Gym", paid: true, in: month)
        var o = try s.upcoming(month, today: date(10), calendar: calendar)
        #expect(o.items.map(\.status) == [.late, .paid])
        #expect(o.remainingMinor == 30_000)
        try s.markRecurring("Gym", paid: false, in: month)
        try s.markRecurring("Internet", paid: false, in: month.shifted(-1))
        o = try s.upcoming(month, today: date(10), calendar: calendar)
        #expect(o.items.map(\.status) == [.late, .due])
        try s.markRecurring("Gym", paid: nil, in: month)
        #expect(try s.upcoming(month, today: date(25), calendar: calendar).items.map(\.status) == [.late, .late])
    }

    @Test func addedByHandJoinsTheTimelineAndCanCorrectAFoundOne() throws {
        let s = try store()
        try s.addRecurring("Rent", amountMinor: 1_500_000, day: 31)
        try s.addRecurring("Gym", amountMinor: 100_000, day: 5)
        let o = try s.upcoming(month, today: date(10), calendar: calendar)
        #expect(o.items.map(\.description) == ["Internet", "Gym", "Rent"])
        #expect(o.items.map(\.day) == [3, 5, 30])
        #expect(o.items.map(\.isManual) == [false, true, true])
        #expect(o.items[1].amountMinor == 100_000 && o.items[1].status == .late)
        try s.ignoreRecurring("Rent")
        #expect(try s.upcoming(month, today: date(10), calendar: calendar).items.map(\.description) == ["Internet", "Gym"])
        #expect(try s.exportFile().recurringMarks?.count == 2)
    }

    @Test func addedInAnotherCurrencyCountsInHryvniasAtTheNBURate() throws {
        let s = try store()
        try s.addRecurring("Cloud", amountMinor: 1_000, currency: "USD", day: 20)
        var item = try #require(try s.upcoming(month, today: date(10), calendar: calendar).items.first { $0.description == "Cloud" })
        #expect(item.amountMinor == 1_000 && item.ownMinor == 1_000 && item.currency == "USD")
        try s.save(rates: [NBURate(date: FX.nbuDate(date(9)), currency: "USD", rate: 41.5)])
        let o = try s.upcoming(month, today: date(10), calendar: calendar)
        item = try #require(o.items.first { $0.description == "Cloud" })
        #expect(item.amountMinor == 41_500 && item.ownMinor == 1_000 && item.currency == "USD")
        #expect(o.remainingMinor >= 41_500)
        let before = try s.ignoreRecurring("Cloud")
        try s.restoreRecurring(before)
        #expect(try s.upcoming(month, today: date(10), calendar: calendar).items.first { $0.description == "Cloud" }?.currency == "USD")
    }

    @Test func historyListsTheMerchantsPaymentsNewestFirst() throws {
        let s = try store()
        #expect(try s.recurringHistory("internet").map(\.amountMinor) == [-30_000, -30_000, -30_000])
        #expect(try s.recurringHistory("gym", limit: 1).map(\.occurredAt) == [date(20, month: 10)])
    }
}
