import Foundation
import Testing

@testable import Domain

private func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

private func totals(_ income: Int, _ spending: Int) -> SummaryTotals {
    SummaryTotals(
        income: income, spending: spending, balance: income - spending,
        savingsRate: income == 0 ? nil : Double(income - spending) / Double(income))
}

private let facts: MonthFacts = {
    var kyiv = Calendar(identifier: .gregorian)
    kyiv.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    return buildFacts(
        month: MonthKey(year: 2026, month: 9),
        current: (
            totals(25_000_000, 4_487_500),
            [CategoryRow(name: "groceries", budget: 3_000_000, sum: 4_487_500, count: 103), CategoryRow(name: "pets", budget: nil, sum: 0, count: 0)],
            [CategoryRow(name: "salary", budget: nil, sum: 25_000_000, count: 2)],
            [
                SummaryTxn(occurredAt: date("2026-09-03T10:00:00Z"), description: "Сільпо", uahMinor: -1_200_000, kind: .expense),
                SummaryTxn(occurredAt: date("2026-09-04T10:00:00Z"), description: "Сільпо", uahMinor: -300_000, kind: .expense),
                SummaryTxn(occurredAt: date("2026-09-05T10:00:00Z"), description: "Apple", uahMinor: -82_400, kind: .expense),
            ]
        ),
        previous: (totals(20_000_000, 4_000_000), [CategoryRow(name: "groceries", budget: 3_000_000, sum: 4_000_000, count: 90)]),
        beforePrevious: [CategoryRow(name: "groceries", budget: 3_000_000, sum: 3_000_000, count: 80)],
        calendar: kyiv,
        locale: Locale(identifier: "uk_UA"))
}()

@Suite struct SummaryTests {
    @Test func computesChangesAndBudgetUseInCode() throws {
        #expect(facts.categories.count == 1)
        let food = facts.categories[0]
        #expect(food.ofBudget == "150%")
        #expect(food.overBudgetBy?.wholeMatch(of: /14\D875 UAH/) != nil)
        #expect(food.change.wholeMatch(of: /4\D875 UAH/) != nil)
        #expect(food.vsAverage.wholeMatch(of: /9\D875 UAH/) != nil)
        #expect(facts.topMerchants.count == 2)
        #expect(facts.topMerchants[1].description == "Apple" && facts.topMerchants[1].spent.wholeMatch(of: /824 UAH/) != nil)
        #expect(facts.topMerchants[0].description == "Сільпо" && facts.topMerchants[0].transactions == 2)
        #expect(facts.topMerchants[0].spent.wholeMatch(of: /15\D000 UAH/) != nil)
    }

    @Test func acceptsNumbersFromTheFactsAndSmallCounts() {
        #expect(unknownNumbers("Food hit 150% of budget, 44 875 UAH over 2 shops.", facts: facts).isEmpty)
    }

    @Test func flagsNumbersTheModelMadeUp() {
        #expect(unknownNumbers("You saved about 300 000 UAH.", facts: facts) == ["300000"])
    }
}

@Suite struct FXTests {
    @Test func keysRatesByTheKyivDate() {
        #expect(FX.nbuDate(date("2026-09-30T21:30:00Z")) == "2026-10-01")
        #expect(FX.nbuDate(date("2026-09-30T20:30:00Z")) == "2026-09-30")
    }

    @Test func buildsTheNBUURL() {
        #expect(FX.nbuURL(currency: "USD", date: "2026-09-03").absoluteString
            == "https://bank.gov.ua/NBUStatService/v1/statdirectory/exchange?valcode=USD&date=20260903&json")
    }

    @Test func valuesUSDTAtTheUSDRate() {
        #expect(FX.nbuCurrency("USDT") == "USD")
        #expect(FX.nbuCurrency("EUR") == "EUR")
    }

    @Test func formatsMoneyByLocale() {
        let m = Money(minor: 123_456, currency: "UAH")
        #expect(m.formatted(locale: Locale(identifier: "en_US")).contains("1,234.56"))
        #expect(m.formatted(locale: Locale(identifier: "uk_UA")).contains("234,56"))
        #expect(Money(minor: 100, currency: "USD").formatted(locale: Locale(identifier: "uk_UA")).contains("$"))
        #expect(Money(minor: 100, currency: "EUR").formatted(locale: Locale(identifier: "uk_UA")).contains("€"))
    }
}

@Suite struct HoldingMathTests {
    @Test func carriesTheLatestValueForwardAndAddsLaterMovements() {
        let snaps = [HoldingSnapshot(recordedAt: date("2026-08-01T00:00:00Z"), amountMinor: 10_000), HoldingSnapshot(recordedAt: date("2026-09-01T00:00:00Z"), amountMinor: 50_000)]
        let moves = [
            HoldingMovement(occurredAt: date("2026-08-15T00:00:00Z"), amountMinor: 99_999),
            HoldingMovement(occurredAt: date("2026-09-10T00:00:00Z"), amountMinor: 20_000),
            HoldingMovement(occurredAt: date("2026-09-12T00:00:00Z"), amountMinor: -5_000),
        ]
        #expect(holdingBalance(snapshots: snaps, movements: moves, at: date("2026-10-01T00:00:00Z")) == 65_000)
        #expect(holdingBalance(snapshots: snaps, movements: moves, at: date("2026-09-11T00:00:00Z")) == 70_000)
    }

    @Test func withdrawalUsesTheLegInTheHoldingCurrency() {
        #expect(withdrawalAmount(amountMinor: -4_200_000, currency: "UAH", opAmountMinor: -100_000, opCurrency: "USD", into: "USD") == 100_000)
        #expect(withdrawalAmount(amountMinor: -50_000, currency: "UAH", opAmountMinor: nil, opCurrency: nil, into: "UAH") == 50_000)
        #expect(withdrawalAmount(amountMinor: -50_000, currency: "UAH", opAmountMinor: nil, opCurrency: nil, into: "EUR") == nil)
    }

    @Test func backdatedMovementTypedAfterTheValueStillCounts() {
        let value = HoldingSnapshot(recordedAt: Date(timeIntervalSince1970: 1_000), amountMinor: 5_000)
        let backdated = HoldingMovement(occurredAt: Date(timeIntervalSince1970: 500), amountMinor: -200, recordedAt: Date(timeIntervalSince1970: 1_500))
        let stale = HoldingMovement(occurredAt: Date(timeIntervalSince1970: 500), amountMinor: -300, recordedAt: Date(timeIntervalSince1970: 600))
        let untyped = HoldingMovement(occurredAt: Date(timeIntervalSince1970: 500), amountMinor: -400)
        let now = Date(timeIntervalSince1970: 2_000)
        #expect(holdingBalance(snapshots: [value], movements: [backdated, stale, untyped], at: now) == 4_800)
    }
}
