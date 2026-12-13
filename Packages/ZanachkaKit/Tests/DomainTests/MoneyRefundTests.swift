import Foundation
import Testing

@testable import Domain

@Suite struct MoneyRefundTests {
    let uk = Locale(identifier: "uk_UA")
    let en = Locale(identifier: "en_US")

    @Test func parsesInEachCurrencysOwnDecimals() {
        #expect(Money.parse("12,5", currency: "UAH", locale: uk) == 1_250)
        #expect(Money.parse("0.004", currency: "BTC", locale: en) == 400_000)
        #expect(Money.parse("1.5", currency: "ETH", locale: en) == 150_000_000)
        #expect(Money.parse("1500", currency: "JPY", locale: en) == 1_500)
        #expect(Money.parse("-1", currency: "UAH", locale: en) == nil)
        #expect(Money(minor: 400_000, currency: "BTC").decimal == Decimal(string: "0.004"))
        #expect(Money(minor: 400_000, currency: "BTC").formatted(locale: en) == "0.004 BTC")
    }

    @Test func addsUpASumTypedAsAnAmount() {
        let uah = { (text: String) in Money.parse(text, currency: "UAH", locale: self.uk) }
        #expect(uah("350 + 240 + 37") == 62_700)
        #expect(uah("12,5+0,5") == 1_300)
        #expect(uah("100 − 20 × 3 ÷ 2") == 7_000)
        #expect(uah("100 ÷ 3 × 3") == 10_000)
        #expect(uah("350 + ") == 35_000)
        #expect(uah("100 ÷ 0") == nil)
        #expect(uah("5 − 10") == nil)
        #expect(uah("5 + + 3") == nil)
        #expect(uah("99999999999 × 99999999999") == nil)
        #expect(Money.parse("0.1 + 0.00000001", currency: "BTC", locale: en) == 10_000_001)
        #expect(Money.isInvalid("1 ÷ 0", currency: "UAH", locale: uk) && !Money.isInvalid("", currency: "UAH", locale: uk))
    }

    @Test func operatorKeysReplaceAWaitingOperator() {
        #expect(AmountSum.appending(.add, to: "350") == "350 + ")
        #expect(AmountSum.appending(.multiply, to: "350 + ") == "350 × ")
        #expect(AmountSum.appending(.add, to: "") == "")
    }

    @Test func currencyPickerShowsSymbolsAndCoinCodes() {
        #expect(Money.symbol("UAH", locale: uk) == "₴")
        #expect(Money.symbol("USD", locale: en) == "$")
        #expect(Money.symbol("BTC", locale: en) == "BTC")
        #expect(Money.pickerName("USD", locale: en) == "$ US Dollar")
        #expect(Money.pickerName("UAH", locale: uk).hasPrefix("₴ Укр"))
        #expect(Money.pickerName("ETH", locale: uk) == "ETH")
    }

    @Test func convertsThroughHryvniaRates() {
        let rates = ["USD": 41.5, "EUR": 45.0, "JPY": 0.27]
        #expect(FX.convert(10_000, from: "USD", to: "UAH") { rates[$0] } == 415_000)
        #expect(FX.convert(415_000, from: "UAH", to: "USD") { rates[$0] } == 10_000)
        #expect(FX.convert(9_000, from: "EUR", to: "USD") { rates[$0] } == 9_759)
        #expect(FX.convert(1_000, from: "JPY", to: "UAH") { rates[$0] } == 27_000)
        #expect(FX.convert(100, from: "GBP", to: "UAH") { rates[$0] } == nil)
    }

    @Test func listsEveryKyivDateAcrossAMonthEnd() {
        #expect(FX.dates(from: "2026-10-30", to: "2026-11-02") == ["2026-10-30", "2026-10-31", "2026-11-01", "2026-11-02"])
        #expect(FX.dates(from: "2026-11-02", to: "2026-11-01").isEmpty)
    }

    @Test func moneyBackFromAShopIsANegativeExpenseForReview() {
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        var rows = [
            ClassTxn(id: "buy", accountID: "a", occurredAt: t0, description: "Fake Shop", amountMinor: -200_000, currency: "UAH",
                     kind: .expense, categoryKey: "shopping", categorySource: .mcc, needsReview: false),
            ClassTxn(id: "back", accountID: "a", occurredAt: t0 + 5 * 86_400, description: "Fake shop ", amountMinor: 200_000, currency: "UAH", kind: .income),
            ClassTxn(id: "other card", accountID: "b", occurredAt: t0 + 86_400, description: "Fake Shop", amountMinor: 1_000, currency: "UAH", kind: .income),
            ClassTxn(id: "too much", accountID: "a", occurredAt: t0 + 86_400, description: "Fake Shop", amountMinor: 300_000, currency: "UAH", kind: .income),
            ClassTxn(id: "late", accountID: "a", occurredAt: t0 + 100 * 86_400, description: "Fake Shop", amountMinor: 1_000, currency: "UAH", kind: .income),
        ]
        markRefunds(&rows)
        #expect(rows[1].kind == .expense && rows[1].categoryKey == "shopping" && rows[1].needsReview)
        #expect(rows[2...].allSatisfy { $0.kind == .income })
    }
}
