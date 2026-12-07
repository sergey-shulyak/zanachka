import Testing

@testable import Domain

private func past(_ spent: Int, byDay: Int = 0, _ categories: [String: Int] = [:], byDayCategories: [String: Int] = [:]) -> PastMonth {
    PastMonth(spentMinor: spent, spentByDayMinor: byDay, categories: categories, categoriesByDay: byDayCategories)
}

@Suite struct RecapTests {
    @Test func monthInProgressReadsPaceAboveKeptAndDue() {
        let items = recapItems(
            spent: 1_700_000, income: 12_500_000, categories: [("groceries", 830_000), ("health", 290_000)],
            past: [past(3_000_000, byDay: 2_100_000, ["health": 58_000]), past(2_800_000, byDay: 1_900_000, ["health": 40_000])],
            day: 5, due: (3, 420_000))
        #expect(items.map(\.id) == ["pace", "above.health", "kept", "due"])
        #expect(items[0].kind == .pace(minor: 1_700_000, usualMinor: 2_000_000))
        #expect(items[1].kind == .above(key: "health", minor: 290_000, usualMinor: 49_000))
    }

    @Test func finishedMonthComparesTotalsAndNamesACategoryBelowUsual() {
        let items = recapItems(
            spent: 3_400_000, income: 3_000_000, categories: [("groceries", 900_000), ("eatingOut", 90_000)],
            past: [past(2_900_000, ["groceries": 850_000, "eatingOut": 240_000]), past(2_700_000, ["groceries": 800_000, "eatingOut": 260_000])],
            day: nil, due: (2, 100_000))
        #expect(items.map(\.id) == ["total", "kept", "below.eatingOut"])
        #expect(items[0].kind == .total(minor: 3_400_000, usualMinor: 2_800_000))
    }

    @Test func oneOddMonthDoesNotSetTheUsual() {
        let items = recapItems(
            spent: 1_700_000, income: 0, categories: [], past: [past(59_000_000), past(2_000_000), past(1_800_000)], day: nil, due: nil)
        #expect(items == [.init(id: "total", kind: .total(minor: 1_700_000, usualMinor: 2_000_000))])
    }

    @Test func noComparisonsWithoutTwoCompleteMonthsNorPaceBeforeTheFifth() {
        let one = recapItems(spent: 500_000, income: 0, categories: [("health", 400_000)], past: [past(100_000, ["health": 1_000])], day: nil, due: nil)
        #expect(one.isEmpty)
        let early = recapItems(spent: 500_000, income: 0, categories: [], past: [past(900_000, byDay: 100_000), past(900_000, byDay: 100_000)], day: 4, due: nil)
        #expect(early.isEmpty)
    }

    @Test func smallOrNoiseRisesAreNotAboveUsual() {
        // Transport is 5% above; pets is far above in share but only 100 ₴ more.
        let items = recapItems(
            spent: 230_000, income: 0, categories: [("transport", 210_000), ("pets", 20_000)],
            past: [past(210_000, ["transport": 200_000, "pets": 10_000]), past(210_000, ["transport": 200_000, "pets": 10_000])],
            day: nil, due: nil)
        #expect(items.map(\.id) == ["total"])
    }

    @Test func showsAtMostFive() {
        let items = recapItems(
            spent: 4_000_000, income: 5_000_000, categories: [("health", 1_000_000), ("pets", 1_000_000), ("gifts", 1_000_000)],
            past: [past(2_000_000, byDay: 1_000_000, ["health": 100_000, "pets": 100_000, "gifts": 100_000]), past(2_000_000, byDay: 1_000_000, ["health": 100_000, "pets": 100_000, "gifts": 100_000])],
            day: 10, due: (1, 10_000))
        #expect(items.count == 5)
        #expect(items.map(\.id).prefix(2) == ["pace", "drivers"])
        #expect(items.last?.id == "kept")
    }

    @Test func budgetsNearOrOverRankAboveCategoriesAboveUsualTotalFirst() {
        let items = recapItems(
            spent: 2_500_000, income: 0, categories: [("health", 900_000), ("groceries", 700_000), ("pets", 100_000)],
            past: [past(2_000_000, byDay: 2_400_000, ["health": 100_000]), past(2_000_000, byDay: 2_400_000, ["health": 100_000])],
            day: 21, due: nil,
            budgets: [
                BudgetUse(key: "groceries", spentMinor: 700_000, budgetMinor: 800_000),
                BudgetUse(key: "health", spentMinor: 900_000, budgetMinor: 800_000),
                BudgetUse(key: "pets", spentMinor: 100_000, budgetMinor: 500_000),
                BudgetUse(key: nil, spentMinor: 2_500_000, budgetMinor: 3_000_000),
            ],
            monthDays: 30)
        // Health is over its budget, so it is not named again as above usual; only 2 budgets show.
        #expect(items.map(\.id) == ["pace", "budget", "budget.health"])
        #expect(items[1].kind == .budget(key: nil, minor: 2_500_000, budgetMinor: 3_000_000, daysLeft: 10))
    }

    @Test func budgetPaceFromTheFifthAndNoPaceOnceTheMonthIsOver() {
        let use = [BudgetUse(key: "eatingOut", spentMinor: 120_000, budgetMinor: 300_000)]
        let early = recapItems(spent: 120_000, income: 0, categories: [], past: [], day: 4, due: nil, budgets: use, monthDays: 30)
        #expect(early.isEmpty)
        let fifth = recapItems(spent: 120_000, income: 0, categories: [], past: [], day: 10, due: nil, budgets: use, monthDays: 30)
        #expect(fifth.map(\.kind) == [.budgetPace(key: "eatingOut", minor: 120_000, budgetMinor: 300_000)])
        let calm = recapItems(spent: 90_000, income: 0, categories: [], past: [], day: 10, due: nil,
            budgets: [BudgetUse(key: "eatingOut", spentMinor: 90_000, budgetMinor: 300_000)], monthDays: 30)
        #expect(calm.isEmpty)
        let done = recapItems(spent: 250_000, income: 0, categories: [], past: [], day: nil, due: nil,
            budgets: [BudgetUse(key: "eatingOut", spentMinor: 250_000, budgetMinor: 300_000)], monthDays: 30)
        #expect(done.map(\.kind) == [.budget(key: "eatingOut", minor: 250_000, budgetMinor: 300_000, daysLeft: nil)])
    }

    @Test func budgetLevelsTurnAt80And100Percent() {
        #expect(BudgetLevel(spentMinor: 79_999, budgetMinor: 100_000) == .fine)
        #expect(BudgetLevel(spentMinor: 80_000, budgetMinor: 100_000) == .near)
        #expect(BudgetLevel(spentMinor: 100_000, budgetMinor: 100_000) == .reached)
        #expect(BudgetLevel(spentMinor: 5, budgetMinor: 0) == .fine)
        #expect(BudgetUse(key: nil, spentMinor: 79_999, budgetMinor: 100_000).percent == 79)
    }

    @Test func driversNameWhatMovedTheMonthByThisDay() {
        let items = recapItems(
            spent: 1_000_000, income: 0, categories: [("eatingOut", 100_000), ("groceries", 600_000)],
            past: [
                past(3_000_000, byDay: 2_000_000, ["eatingOut": 900_000], byDayCategories: ["eatingOut": 800_000, "groceries": 600_000]),
                past(3_000_000, byDay: 2_000_000, ["eatingOut": 900_000], byDayCategories: ["eatingOut": 800_000, "groceries": 600_000]),
            ],
            day: 12, due: nil)
        #expect(items.map(\.kind) == [.pace(minor: 1_000_000, usualMinor: 2_000_000), .drivers(keys: ["eatingOut"], more: false)])
    }

    @Test func noDriversWithinTenPercentNorWhenTheyAreAlreadyNamed() {
        let same = recapItems(
            spent: 1_950_000, income: 0, categories: [("eatingOut", 100_000)],
            past: [past(3_000_000, byDay: 2_000_000, byDayCategories: ["eatingOut": 150_000]), past(3_000_000, byDay: 2_000_000, byDayCategories: ["eatingOut": 150_000])],
            day: 12, due: nil)
        #expect(!same.contains { $0.id == "drivers" })
        let named = recapItems(
            spent: 3_400_000, income: 0, categories: [("health", 1_500_000)],
            past: [past(2_000_000, ["health": 100_000]), past(2_000_000, ["health": 100_000])], day: nil, due: nil)
        #expect(named.map(\.id) == ["total", "above.health"])
    }

    @Test func billsAgainstIncomeNotSpentYetReplaceThePlainDueLine() {
        let short = recapItems(spent: 900_000, income: 1_000_000, categories: [], past: [], day: 10, due: (2, 300_000))
        #expect(short.map(\.kind) == [.bills(dueMinor: 300_000, leftMinor: 100_000), .kept(incomeMinor: 1_000_000, spentMinor: 900_000)])
        let roomy = recapItems(spent: 200_000, income: 1_000_000, categories: [], past: [], day: 10, due: (2, 300_000))
        #expect(roomy.map(\.id) == ["kept", "due"])
        let noIncome = recapItems(spent: 200_000, income: 0, categories: [], past: [], day: 10, due: (2, 300_000))
        #expect(noIncome.map(\.id) == ["due"])
        let overspent = recapItems(spent: 1_200_000, income: 1_000_000, categories: [], past: [], day: 10, due: (2, 300_000))
        #expect(overspent.map(\.id) == ["kept", "due"])
    }

    @Test func signalsRankAfterBudgetsAndCategories() {
        let items = recapItems(
            spent: 500_000, income: 600_000, categories: [], past: [], day: 10, due: nil,
            signals: [
                .init(id: "visits", kind: .visits(name: "Shop", key: nil, count: 5, minor: 1_000)),
                .init(id: "purchase", kind: .bigPurchase(key: "shopping", minor: 300_000, usualMinor: 50_000)),
                .init(id: "income", kind: .incomeTiming(days: 4, pending: false)),
            ])
        #expect(items.map(\.id) == ["purchase", "kept", "income", "visits"])
    }

    @Test func emptyMonthHasNoInsights() {
        #expect(recapItems(spent: 0, income: 0, categories: [], past: [], day: nil, due: nil).isEmpty)
    }
}
