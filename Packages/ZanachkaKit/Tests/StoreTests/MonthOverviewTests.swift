import Domain
import Foundation
import Store
import Testing

@Suite struct MonthOverviewTests {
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
        try s.save(accounts: [Account(id: "a"), Account(id: "b", maskedPans: "444433******0001")])
        try s.save(transactions: [
            BankTransaction(id: "1", accountID: "a", occurredAt: date(3), description: "Shop A", mcc: 5411, amountMinor: -10_000, currency: "UAH"),
            BankTransaction(id: "2", accountID: "a", occurredAt: date(3), description: "Mystery", amountMinor: -5_000, currency: "UAH"),
            BankTransaction(id: "3", accountID: "a", occurredAt: date(4), description: "Переказ на картку", amountMinor: -50_000, currency: "UAH"),
            BankTransaction(id: "4", accountID: "b", occurredAt: date(4), description: "З чорної картки", amountMinor: 50_000, currency: "UAH"),
            BankTransaction(id: "5", accountID: "a", occurredAt: date(10, month: 10), description: "Mystery", amountMinor: -2_000, currency: "UAH"),
        ])
        return s
    }

    @Test func totalsSkipTransfersAndGroupByDay() throws {
        let o = try store().monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.spentMinor == 15_000)
        #expect(o.previousSpentMinor == 2_000)
        #expect(o.categories.map(\.key) == ["groceries", "other"])
        #expect(o.categories.map(\.previousMinor) == [0, 2_000])
        #expect(o.days.map { $0.rows.count } == [2, 2])
        #expect(o.history.count == 6)
        #expect(o.history.last?.spentMinor == 15_000)
    }

    @Test func monthFacesMatchTheOverviewTotals() throws {
        let s = try store()
        let faces = try s.monthFaces([MonthKey(year: 2026, month: 10), MonthKey(year: 2026, month: 11), MonthKey(year: 2026, month: 9)], calendar: calendar)
        #expect(faces.map(\.month.month) == [10, 11, 9])
        let o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(faces[1].spentMinor == o.spentMinor && faces[1].incomeMinor == o.incomeMinor && faces[1].categories == o.categories)
        #expect(faces[0].spentMinor == 2_000 && faces[0].categories.map(\.key) == ["other"])
        #expect(faces[2].spentMinor == 0 && faces[2].categories.isEmpty)
    }

    @Test func categoryDetailKeepsOnlyItsSpending() throws {
        let d = try store().categoryDetail("other", month: MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(d.history.map(\.spentMinor) == [0, 0, 0, 0, 2_000, 5_000])
        #expect(d.days.flatMap(\.rows).map(\.id) == ["2"])
    }

    @Test func laterMovesBehindTheRestInMarkedOrder() throws {
        let s = try store()
        try s.save(transactions: [
            BankTransaction(id: "6", accountID: "a", occurredAt: date(5), description: "Riddle", amountMinor: -3_000, currency: "UAH")
        ])
        let month = MonthKey(year: 2026, month: 11)
        let ids = try s.monthOverview(month, calendar: calendar).review.map(\.id)
        try #require(ids == ["6", "2"])
        try s.markLater(ids[0], at: Date(timeIntervalSince1970: 1))
        #expect(try s.monthOverview(month, calendar: calendar).review.map(\.id) == [ids[1], ids[0]])
        try s.markLater(ids[1], at: Date(timeIntervalSince1970: 2))
        #expect(try s.monthOverview(month, calendar: calendar).review.map(\.id) == ids)
    }

    @Test func undoingLaterRestoresTheQueue() throws {
        let s = try store()
        try s.save(transactions: [
            BankTransaction(id: "6", accountID: "a", occurredAt: date(5), description: "Riddle", amountMinor: -3_000, currency: "UAH")
        ])
        let month = MonthKey(year: 2026, month: 11)
        let ids = try s.monthOverview(month, calendar: calendar).review.map(\.id)
        #expect(try s.markLater(ids[0], at: Date(timeIntervalSince1970: 1)) == nil)
        try s.markLater(ids[1], at: Date(timeIntervalSince1970: 2))
        let previous = try s.markLater(ids[0], at: Date(timeIntervalSince1970: 3))
        #expect(previous == Date(timeIntervalSince1970: 1))
        try s.unmarkLater(ids[0], restoring: previous)
        #expect(try s.monthOverview(month, calendar: calendar).review.map(\.id) == ids)
        try s.unmarkLater(ids[1], restoring: nil)
        try s.unmarkLater(ids[0], restoring: nil)
        #expect(try s.monthOverview(month, calendar: calendar).review.map(\.id) == ids)
    }

    @Test func undoRestoresThePreviousCategory() throws {
        let s = try store()
        let month = MonthKey(year: 2026, month: 11)
        let id = try s.monthOverview(month, calendar: calendar).review[0].id
        let first = try s.setCategory("health", for: id)
        try s.undo(first)
        #expect(try s.monthOverview(month, calendar: calendar).review.map(\.id).contains(id))

        try s.setCategory("health", for: id)
        let second = try s.setCategory("groceries", for: id)
        try s.undo(second)
        #expect(try s.category(for: id)?.categoryKey == "health")
        #expect(try s.categoryConflicts().isEmpty)
    }

    @Test func reviewListsUnlabelledWithCandidatesAndDecisionsClearIt() throws {
        let s = try store()
        try s.setCategory("eatingOut", for: "5")
        var o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.review.map(\.id) == ["2"])
        #expect(o.review[0].candidates.first == "eatingOut")
        #expect(o.review[0].candidates.count == 3)

        try s.setCategory("health", for: "2")
        o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.review.isEmpty)
        #expect(o.categories.map(\.key) == ["groceries", "health"])
    }

    @Test func searchMatchesDescriptionOrCategoryNewestFirst() throws {
        let s = try store()
        #expect(try s.search("mystery").flatMap(\.rows).map(\.id) == ["2", "5"])
        #expect(try s.search("zzz", categoryKeys: ["groceries"]).flatMap(\.rows).map(\.id) == ["1"])
        #expect(try s.search("  ").isEmpty)
    }

    @Test func searchTokensLimitCategoriesAndLatinFindsCyrillic() throws {
        let s = try store()
        try s.save(transactions: [
            BankTransaction(id: "6", accountID: "a", occurredAt: date(5), description: "Сільпо", mcc: 5411, amountMinor: -3_000, currency: "UAH")
        ])
        #expect(try s.search("silpo").flatMap(\.rows).map(\.id) == ["6"])
        #expect(try s.search("", only: ["groceries"]).flatMap(\.rows).map(\.id) == ["6", "1"])
        #expect(try s.search("shop", only: ["groceries"]).flatMap(\.rows).map(\.id) == ["1"])
        #expect(try s.search("mystery", only: ["groceries"]).isEmpty)
    }

    @Test func lastManualEntryIsTheLatestTyped() throws {
        let s = try store()
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 0)
        try s.addManualEntry(from: cash.id, description: "Coffee", amountMinor: 100, categoryKey: "eatingOut", at: date(2))
        try s.addManualEntry(from: cash.id, description: "Bread", amountMinor: 100, categoryKey: "groceries", at: date(6))
        #expect(try s.lastManualEntry()?.categoryKey == "groceries")
    }

    @Test func lastManualEntryPerKind() throws {
        let s = try store()
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 0)
        try s.addManualEntry(from: cash.id, description: "Pay", amountMinor: 100, categoryKey: "salary", kind: "income", at: date(2))
        try s.addManualEntry(from: cash.id, description: "Bread", amountMinor: 100, categoryKey: "groceries", at: date(6))
        #expect(try s.lastManualEntry(kind: "income")?.categoryKey == "salary")
        #expect(try s.lastManualEntry(kind: "expense")?.categoryKey == "groceries")
        #expect(try s.lastManualEntry(kind: "transfer") == nil)
    }

    @Test func frequentSpendingCountsSpendingOnlyMostFirst() throws {
        let s = try store()
        try s.setCategory("health", for: "2")
        try s.setCategory("health", for: "5")
        let all = try s.frequentSpending()
        #expect(all.categoryKeys == ["health", "groceries"])
        #expect(all.merchants == ["Mystery", "Shop A"])
        #expect(try s.frequentSpending(limit: 1).merchants == ["Mystery"])
    }

    @Test func alwaysRuleSortsTheMerchantAndReplacesItsOlderRule() throws {
        let s = try store()
        try s.addRule(merchant: " mystery ", sign: .outgoing, categoryKey: "health")
        var o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.review.isEmpty)
        #expect(o.categories.map(\.key) == ["groceries", "health"])

        try s.addRule(merchant: "Mystery", sign: .outgoing, categoryKey: "transport")
        #expect(try s.rules().map(\.categoryKey) == ["transport"])
        o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.categories.map(\.key) == ["groceries", "transport"])
    }

    @Test func deletingARuleSendsTheMerchantBackToReview() throws {
        let s = try store()
        let rule = try s.addRule(merchant: "Mystery", sign: .outgoing, categoryKey: "health")
        #expect(try s.rule(merchant: " mystery ", sign: .outgoing)?.categoryKey == "health")
        #expect(try s.rule(merchant: "Mystery", sign: .incoming) == nil)

        try s.deleteRule(rule.id)
        #expect(try s.rules().isEmpty)
        #expect(try !s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar).review.isEmpty)
    }

    @Test func rowsNameTheirCardOrHolding() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a", title: "black", currency: "USD")])
        try s.save(transactions: [BankTransaction(id: "1", accountID: "a", occurredAt: date(3), description: "Shop", amountMinor: -100, currency: "USD")])
        let cash = try s.addHolding(name: "Cash $", currency: "USD", amountMinor: 10_000, at: date(1))
        try s.addManualEntry(from: cash.id, description: "Market", amountMinor: 300, categoryKey: "groceries", at: date(5))
        let rows = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar).days.flatMap(\.rows)
        #expect(Set(rows.compactMap(\.source)) == ["Mono Black USD", "Cash $"])
    }

    @Test func monthsWithDataNewestFirst() throws {
        #expect(try store().monthsWithData(calendar: calendar) == [MonthKey(year: 2026, month: 11), MonthKey(year: 2026, month: 10)])
    }

    @Test func manualEntriesCountAsSpending() throws {
        let s = try store()
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 100_000, at: date(1))
        try s.addManualEntry(from: cash.id, description: "Market", amountMinor: 3_000, categoryKey: "groceries", at: date(5))
        let o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.spentMinor == 18_000)
        #expect(o.days.first?.rows.first?.isManual == true)
    }

    @Test func otherCurrenciesCountAtTheRateOfTheirDay() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "usd", currency: "USD"), Account(id: "uah")])
        try s.save(transactions: [
            BankTransaction(id: "u1", accountID: "usd", occurredAt: date(3), description: "Shop A", mcc: 5411, amountMinor: -1_000, currency: "USD"),
            BankTransaction(id: "u2", accountID: "usd", occurredAt: date(9), description: "Shop A", mcc: 5411, amountMinor: -1_000, currency: "USD"),
            // Paid in hryvnias from the dollar card: the hryvnia leg is exact.
            BankTransaction(
                id: "u3", accountID: "usd", occurredAt: date(9), description: "Shop B", mcc: 5411, amountMinor: -250, currency: "USD",
                opAmountMinor: -10_000, opCurrency: "UAH"),
        ])
        var o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.spentMinor == 10_000)
        #expect(o.hasUncounted)

        try s.save(rates: [NBURate(date: "2026-11-02", currency: "USD", rate: 40), NBURate(date: "2026-11-08", currency: "USD", rate: 42)])
        o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.spentMinor == 40_000 + 42_000 + 10_000)
        #expect(o.categories.map(\.spentMinor) == [92_000])
        #expect(!o.hasUncounted)

        let cash = try s.addHolding(name: "Cash $", currency: "USD", amountMinor: 10_000, at: date(1))
        try s.addManualEntry(from: cash.id, description: "Market", amountMinor: 500, categoryKey: "groceries", at: date(10))
        #expect(try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar).spentMinor == 92_000 + 21_000)
    }

    @Test func cashTakenOutIsNotSpendingWhatItBuysIs() throws {
        let s = try store()
        try s.save(transactions: [
            BankTransaction(id: "atm", accountID: "a", occurredAt: date(5), description: "ATM", mcc: 6011, amountMinor: -100_000, currency: "UAH")
        ])
        let cash = try s.addHolding(name: "Cash", currency: "UAH", amountMinor: 0, at: date(1))
        try s.markWithdrawal("atm", into: cash.id)
        try s.addManualEntry(from: cash.id, description: "Market", amountMinor: 30_000, categoryKey: "groceries", at: date(6))
        let o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.spentMinor == 15_000 + 30_000)
        let atm = try #require(o.days.flatMap(\.rows).first { $0.id == "atm" })
        #expect(atm.kind == .transfer && atm.holdingID == cash.id)
        #expect(!o.review.contains { $0.id == "atm" })

        try s.markWithdrawal("atm", into: nil)
        #expect(try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar).spentMinor == 15_000 + 30_000 + 100_000)
    }

    @Test func refundLowersSpendingInItsCategory() throws {
        let s = try store()
        try s.save(transactions: [
            BankTransaction(id: "back", accountID: "a", occurredAt: date(7), description: "Shop A", mcc: 5411, amountMinor: 4_000, currency: "UAH")
        ])
        let o = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(o.spentMinor == 11_000)
        #expect(o.incomeMinor == 0)
        #expect(o.categories.first { $0.key == "groceries" }?.spentMinor == 6_000)

        // Without a merchant type the refund is only guessed from the earlier payment, so it goes to Review.
        try s.save(transactions: [
            BankTransaction(id: "kiosk", accountID: "a", occurredAt: date(8), description: "Kiosk", amountMinor: -3_000, currency: "UAH"),
            BankTransaction(id: "kiosk back", accountID: "a", occurredAt: date(9), description: "Kiosk", amountMinor: 3_000, currency: "UAH"),
        ])
        try s.setCategory("eatingOut", for: "kiosk")
        let k = try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: calendar)
        #expect(k.spentMinor == 11_000)
        #expect(k.incomeMinor == 0)
        #expect(k.review.first { $0.id == "kiosk back" }?.row.categoryKey == "eatingOut")
    }

    @Test func monthEdgesFollowTheUsersTimeZone() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a")])
        // 23:30 on 30 November in New York is already 1 December in Kyiv.
        let late = newYork.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 30))!
        try s.save(transactions: [BankTransaction(id: "x", accountID: "a", occurredAt: late, description: "Shop A", mcc: 5411, amountMinor: -1_000, currency: "UAH")])
        #expect(try s.monthOverview(MonthKey(year: 2026, month: 11), calendar: newYork).spentMinor == 1_000)
        #expect(try s.monthOverview(MonthKey(year: 2026, month: 12), calendar: calendar).spentMinor == 1_000)
    }

    @Test func sampleHasAReviewQueue() throws {
        let now = date(20)
        let o = try Store.sample(now: now, calendar: calendar).monthOverview(MonthKey(now, calendar: calendar), calendar: calendar)
        #expect(o.spentMinor > 0)
        #expect(!o.review.isEmpty)
    }
}
