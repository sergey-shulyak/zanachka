import Foundation
import Testing

@testable import Domain

private struct Target: RuleTarget {
    var accountID = "1"
    var description = ""
    var counterparty: String?
    var counterIban: String?
    var mcc: Int?
    var amountMinor = -10_000
}

private let mono = AccountInfo(id: "1", bank: "monobank", currency: "UAH")
private let kredo = AccountInfo(id: "2", bank: "Kredobank", currency: "UAH")

// Generic rules in the shape of the web app's rule file.
private let rules: [RuleSpec] =
    [
        RuleSpec(id: "gymBig", priority: 1, matchDescRegex: "^GymClub", matchMinAbsMinor: 1_000_000, setsCategoryKey: "sport"),
        RuleSpec(id: "gymSmall", priority: 2, matchDescRegex: "^GymClub", setsCategoryKey: "eatingOut"),
        RuleSpec(id: "partner", priority: 3, matchDescRegex: "^Person A\\.$", matchSign: .outgoing, setsCategoryKey: "groceries"),
        RuleSpec(id: "garage", priority: 4, matchCounterparty: "444411****1111", setsCategoryKey: "rent"),
        RuleSpec(id: "kredo", priority: 5, matchDescRegex: "^MONODirect", matchBank: "Kredobank", setsKind: .transfer),
        RuleSpec(id: "shop", priority: 6, matchDescRegex: "^Продукти24", matchMcc: [5999], setsCategoryKey: "groceries"),
        RuleSpec.always(id: "phone", priority: 7, description: "Київстар", sign: .outgoing, categoryKey: "utilities"),
    ] + BuiltInCategory.merchantRules()

@Suite struct RulesTests {
    @Test func splitsByAmount() {
        #expect(findRule(rules, Target(description: "GymClub", amountMinor: -1_800_000), account: mono)?.setsCategoryKey == "sport")
        #expect(findRule(rules, Target(description: "GymClub", amountMinor: -18_000), account: mono)?.setsCategoryKey == "eatingOut")
    }

    @Test func respectsSign() {
        #expect(findRule(rules, Target(description: "Person A."), account: mono)?.setsCategoryKey == "groceries")
        #expect(findRule(rules, Target(description: "Person A.", amountMinor: 10_000), account: mono) == nil)
    }

    @Test func matchesMaskedCardsWhateverTheNumberOfStars() {
        #expect(findRule(rules, Target(description: "444411******1111", mcc: 4829), account: mono)?.setsCategoryKey == "rent")
    }

    @Test func limitsBankScopedRulesToThatBank() {
        let t = Target(description: "MONODirect", amountMinor: -5_000_000)
        #expect(findRule(rules, t, account: kredo)?.setsKind == .transfer)
        #expect(findRule(rules, t, account: mono) == nil)
    }

    @Test func requiresBothDescriptionAndMcc() {
        #expect(findRule(rules, Target(description: "Продукти24", mcc: 5999), account: mono)?.setsCategoryKey == "groceries")
        #expect(findRule(rules, Target(description: "Other shop", mcc: 5999), account: mono) == nil)
    }

    @Test func tellsMccOnlyRulesApart() {
        #expect(isMccOnly(findRule(rules, Target(mcc: 5411), account: mono)!))
        #expect(!isMccOnly(findRule(rules, Target(description: "Київстар"), account: mono)!))
    }

    @Test func alwaysRuleEscapesTheDescription() {
        let rule = RuleSpec.always(id: "x", priority: 1, description: " A+B (1) ", sign: .outgoing, categoryKey: "other")
        #expect(ruleMatches(rule, Target(description: "a+b (1)"), account: mono))
        #expect(!ruleMatches(rule, Target(description: "aab (1)"), account: mono))
    }
}
