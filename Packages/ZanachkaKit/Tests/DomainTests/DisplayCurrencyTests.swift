import Domain
import Foundation
import Testing

@Suite struct DisplayCurrencyTests {
    @Test func unknownStoredValueIsHryvnias() {
        #expect(DisplayCurrency(stored: "EUR") == .eur)
        #expect(DisplayCurrency(stored: "GBP") == .gbp)
        #expect(DisplayCurrency(stored: "CHF") == .uah)
        #expect(DisplayCurrency(stored: "") == .uah)
    }

    @Test func convertsAtOneRateAndFallsBackWithoutIt() {
        #expect(DisplayCurrency.usd.money(415_00, rate: 41.5) == Money(minor: 10_00, currency: "USD"))
        #expect(DisplayCurrency.eur.money(415_00, rate: 50) == Money(minor: 8_30, currency: "EUR"))
        #expect(DisplayCurrency.pln.money(415_00, rate: 10) == Money(minor: 41_50, currency: "PLN"))
        #expect(DisplayCurrency.uah.money(415_00, rate: 41.5) == Money.init(minor: 415_00, currency: "UAH"))
        #expect(DisplayCurrency.usd.money(415_00, rate: nil) == Money(minor: 415_00, currency: "UAH"))
        #expect(DisplayCurrency.usd.money(415_00, rate: 0) == Money(minor: 415_00, currency: "UAH"))
    }

    @Test func currentMonthUsesTodayAndPastMonthItsLastDay() {
        let calendar = FX.kyiv
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 15))!
        #expect(DisplayCurrency.rateDay(MonthKey(year: 2026, month: 12), now: now, calendar: calendar) == "2026-12-13")
        #expect(DisplayCurrency.rateDay(MonthKey(year: 2026, month: 11), now: now, calendar: calendar) == "2026-11-30")
        #expect(DisplayCurrency.rateDay(MonthKey(year: 2026, month: 2), now: now, calendar: calendar) == "2026-02-28")
        #expect(DisplayCurrency.rateDay(MonthKey(year: 2025, month: 12), now: now, calendar: calendar) == "2025-12-31")
    }
}
