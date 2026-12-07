import Foundation
import Testing

@testable import Domain

private let kyiv: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    return c
}()

private func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

private func row(_ description: String, _ iso: String, _ uah: Int) -> OutRow {
    OutRow(description: description, categoryKey: "rent", amountMinor: -uah * 100, occurredAt: date(iso))
}

private let rows: [OutRow] =
    [
        row("Landlord", "2026-08-12T10:00:00Z", 15000),
        row("Landlord", "2026-09-12T10:00:00Z", 15000),
        row("Kyivstar", "2026-07-10T10:00:00Z", 450),
        row("Kyivstar", "2026-09-10T10:00:00Z", 500),
        row("Kyivstar", "2026-10-10T10:00:00Z", 500),
    ]
    // Weekly: never a bill.
    + [1, 8, 15, 22].map { row("Сільпо", String(format: "2026-09-%02dT10:00:00Z", $0), 900) }
    + [1, 8].map { row("Сільпо", "2026-08-0\($0)T10:00:00Z", 900) }
    // Amount swings too much.
    + [row("ZARA", "2026-08-05T10:00:00Z", 2000), row("ZARA", "2026-09-05T10:00:00Z", 28000)]

private let october = MonthKey(year: 2026, month: 10)

@Suite struct RecurringTests {
    @Test func findsMonthlyBillsAndTheirStatus() {
        let out = findRecurring(rows, month: october, today: date("2026-10-20T10:00:00Z"), calendar: kyiv)
        #expect(out.map(\.description) == ["Kyivstar", "Landlord"])
        #expect(out[0].day == 10 && out[0].seen == 2 && out[0].paid == 50_000 && out[0].status == .paid)
        #expect(out[1].amount == 1_500_000 && out[1].day == 12 && out[1].status == .late)
    }

    @Test func marksABillDueWhenItsDayHasNotCome() {
        let out = findRecurring(rows, month: october, today: date("2026-10-05T10:00:00Z"), calendar: kyiv)
        #expect(out[1].status == .due)
    }

    @Test func monthBoundariesFollowTheCalendarTimeZone() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let instant = date("2026-09-30T21:30:00Z")
        #expect(MonthKey(instant, calendar: kyiv) == october)
        #expect(MonthKey(instant, calendar: utc) == MonthKey(year: 2026, month: 9))
        #expect(MonthKey(year: 2026, month: 1).shifted(-1) == MonthKey(year: 2025, month: 12))
    }
}

private func labelled(_ id: String, _ description: String, amount: Int = -10_000, kind: Kind = .expense, category: String? = "c7") -> LabelledRow {
    LabelledRow(id: id, accountID: "1", description: description, amountMinor: amount, kind: kind, categoryKey: category)
}

@Suite struct SuggestTests {
    @Test func suggestsARuleForADescriptionFixedTheSameWayTwice() {
        let out = suggestRules([labelled("1", "Барбер Ігор"), labelled("2", " барбер ігор "), labelled("3", "Once")], rules: [], accounts: [], dismissed: [])
        #expect(out.count == 1)
        #expect(out[0].transactionID == "1" && out[0].pattern == "^Барбер Ігор$" && out[0].sign == .outgoing)
        #expect(out[0].target == .category("c7") && out[0].count == 2)
    }

    @Test func skipsConflictingLabelsCoveredRowsAndDismissedKeys() {
        #expect(suggestRules([labelled("1", "A"), labelled("2", "A", category: "c8")], rules: [], accounts: [], dismissed: []).isEmpty)
        let same = [labelled("1", "B"), labelled("2", "B")]
        let covering = RuleSpec(id: "r", priority: 1, matchDescRegex: "^B$", setsCategoryKey: "c7")
        #expect(suggestRules(same, rules: [covering], accounts: [], dismissed: []).isEmpty)
        let wrong = RuleSpec(id: "r", priority: 1, matchDescRegex: "^B$", setsCategoryKey: "c9")
        #expect(suggestRules(same, rules: [wrong], accounts: [], dismissed: []).count == 1)
        #expect(suggestRules(same, rules: [], accounts: [], dismissed: ["out|b|cc7"]).isEmpty)
    }

    @Test func handlesManualTransfersAndKeepsInAndOutApart() {
        let out = suggestRules(
            [labelled("1", "Card", kind: .transfer, category: nil), labelled("2", "Card", kind: .transfer, category: nil),
             labelled("3", "Card", amount: 500, kind: .income, category: "c2")],
            rules: [], accounts: [], dismissed: [])
        #expect(out.count == 1 && out[0].target == .transfer)
    }
}
