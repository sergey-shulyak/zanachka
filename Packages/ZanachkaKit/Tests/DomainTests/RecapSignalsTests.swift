import Foundation
import Testing

@testable import Domain

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()
private let month = MonthKey(year: 2026, month: 9)

private func at(_ m: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: m, day: day, hour: 12))!
}
private func pay(_ name: String, _ key: String?, _ minor: Int, _ m: Int, _ day: Int) -> RecapPayment {
    RecapPayment(description: name, categoryKey: key, minor: minor, occurredAt: at(m, day))
}
private func out(_ name: String, _ minor: Int, _ m: Int, _ day: Int) -> OutRow {
    OutRow(description: name, categoryKey: "subscriptions", amountMinor: -minor, occurredAt: at(m, day))
}

@Suite struct RecapSignalsTests {
    @Test func aBigPurchaseIsThreeTimesTheUsualPaymentAndAtLeast2000() {
        let history = (1...6).map { pay("Shop", "shopping", 50_000, 8, $0) }
        #expect(bigPurchase([pay("Shop", "shopping", 400_000, 9, 3), pay("Shop", "shopping", 60_000, 9, 4)], history: history)
            == .init(id: "purchase", kind: .bigPurchase(key: "shopping", minor: 400_000, usualMinor: 50_000)))
        #expect(bigPurchase([pay("Shop", "shopping", 140_000, 9, 3)], history: history) == nil)
        let small = (1...6).map { pay("Kiosk", "groceries", 5_000, 8, $0) }
        #expect(bigPurchase([pay("Kiosk", "groceries", 150_000, 9, 3)], history: small) == nil)
        #expect(bigPurchase([pay("Shop", "shopping", 400_000, 9, 3)], history: Array(history.prefix(4))) == nil)
    }

    @Test func aRegularPaymentThatChangedItsAmount() {
        let rows = [out("Streamly", 19_900, 6, 5), out("Streamly", 19_900, 7, 5), out("Streamly", 19_900, 8, 5), out("Streamly", 24_900, 9, 5)]
        let regulars = findRecurring(rows, month: month, today: at(9, 20), calendar: calendar)
        #expect(regularPayment(rows, regulars: regulars, month: month, today: at(9, 20), calendar: calendar)
            == .init(id: "regular", kind: .regularChanged(name: "Streamly", key: "subscriptions", minor: 24_900, previousMinor: 19_900)))
        let drift = [out("Cloud", 40_000, 7, 5), out("Cloud", 40_000, 8, 5), out("Cloud", 41_500, 9, 5)]
        #expect(regularPayment(drift, regulars: findRecurring(drift, month: month, today: at(9, 20), calendar: calendar), month: month, today: at(9, 20), calendar: calendar) == nil)
    }

    @Test func aPaymentThatBecameRegularThisMonth() {
        let rows = [out("Old", 10_000, 5, 1), out("Music", 9_900, 8, 12), out("Music", 9_900, 9, 12)]
        #expect(regularPayment(rows, regulars: [], month: month, today: at(9, 20), calendar: calendar)
            == .init(id: "regular", kind: .newRegular(name: "Music", key: "subscriptions", minor: 9_900)))
        #expect(regularPayment(rows, regulars: [], ignored: ["music"], month: month, today: at(9, 20), calendar: calendar) == nil)
        // Without two earlier months on record, everything would look new.
        #expect(regularPayment(Array(rows.dropFirst()), regulars: [], month: month, today: at(9, 20), calendar: calendar) == nil)
    }

    @Test func theMostVisitedMerchantNeedsFourVisitsAndAClearLead() {
        let four = (1...4).map { pay("Green Basket ", "groceries", 10_000, 9, $0) }
        #expect(mostVisited(four + [pay("Café", "eatingOut", 5_000, 9, 2)])
            == .init(id: "visits", kind: .visits(name: "Green Basket", key: "groceries", count: 4, minor: 40_000)))
        #expect(mostVisited(Array(four.prefix(3))) == nil)
        #expect(mostVisited(four + (1...4).map { pay("Café", "eatingOut", 5_000, 9, $0) }) == nil)
    }

    @Test func incomeEarlierLaterOrStillPending() {
        let past = [pay("Salary", nil, 5_000_000, 6, 5), pay("Salary", nil, 5_000_000, 7, 5), pay("Salary", nil, 5_000_000, 8, 6)]
        #expect(incomeTiming(past + [pay("Salary", nil, 5_000_000, 9, 1)], month: month, today: at(9, 20), calendar: calendar)
            == .init(id: "income", kind: .incomeTiming(days: -4, pending: false)))
        #expect(incomeTiming(past + [pay("Salary", nil, 5_000_000, 9, 9)], month: month, today: at(9, 20), calendar: calendar)
            == .init(id: "income", kind: .incomeTiming(days: 4, pending: false)))
        #expect(incomeTiming(past + [pay("Salary", nil, 5_000_000, 9, 6)], month: month, today: at(9, 20), calendar: calendar) == nil)
        #expect(incomeTiming(past, month: month, today: at(9, 9), calendar: calendar) == .init(id: "income", kind: .incomeTiming(days: 4, pending: true)))
        #expect(incomeTiming(past, month: month, today: at(9, 6), calendar: calendar) == nil)
        #expect(incomeTiming(past, month: month, today: at(10, 2), calendar: calendar) == nil)
        let small = [pay("Cashback", nil, 5_000, 7, 1), pay("Cashback", nil, 5_000, 8, 1), pay("Cashback", nil, 5_000, 9, 20)]
        #expect(incomeTiming(small, month: month, today: at(9, 25), calendar: calendar) == nil)
    }
}
