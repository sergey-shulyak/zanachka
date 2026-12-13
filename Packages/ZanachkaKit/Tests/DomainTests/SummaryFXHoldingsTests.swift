import Foundation
import Testing

@testable import Domain

private func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

@Suite struct FXTests {
    @Test func keysRatesByTheKyivDate() {
        #expect(FX.nbuDate(date("2026-09-30T21:30:00Z")) == "2026-10-01")
        #expect(FX.nbuDate(date("2026-09-30T20:30:00Z")) == "2026-09-30")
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
