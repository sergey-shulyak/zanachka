import Foundation
import Testing

@testable import Domain

private struct Payment: RuleTarget {
    var accountID = "1"
    var description: String
    var counterparty: String?
    var counterIban: String?
    var mcc: Int?
    var amountMinor = -10_000
}

private let rules = BuiltInCategory.merchantRules()

private func category(_ description: String, mcc: Int? = nil, amountMinor: Int = -10_000) -> String? {
    findRule(rules, Payment(description: description, mcc: mcc, amountMinor: amountMinor), account: nil)?.setsCategoryKey
}

@Suite struct MerchantMapTests {
    @Test(arguments: [
        ("YouTube Premium", "subscriptions"), ("Netflix", "subscriptions"), ("Spotify", "subscriptions"),
        ("Apple", "subscriptions"), ("APPLE.COM/BILL", "subscriptions"), ("Google One", "subscriptions"),
        ("Bolt", "transport"), ("Bolt Food", "eatingOut"), ("Uklon", "transport"),
        ("АТБ", "groceries"), ("АТБ-маркет", "groceries"), ("Сільпо", "groceries"),
        ("Нова пошта", "shopping"), ("Nova Poshta", "shopping"),
    ])
    func wellKnownBrands(description: String, key: String) {
        #expect(category(description) == key)
    }

    @Test func brandsBeatTheMerchantType() {
        #expect(category("YouTube", mcc: 5411) == "subscriptions")
    }

    @Test func onlyWholeNamesAndOnlySpending() {
        #expect(category("Apple Store") == nil)
        #expect(category("Netflix", amountMinor: 10_000) == nil)
    }

    @Test(arguments: [4899, 5815, 5817, 5818])
    func digitalMerchantTypesAreSubscriptions(mcc: Int) {
        #expect(category("Some service", mcc: mcc) == "subscriptions")
    }

    @Test func mapRulesAreNeverTheUsers() {
        let rows = classify(
            fresh: [ClassTxn(id: "1", accountID: "1", occurredAt: Date(), description: "Netflix", amountMinor: -10_000, currency: "UAH")],
            pool: [], context: ClassifyContext(accounts: [], rules: rules, categoryType: BuiltInCategory.types)
        ).fresh
        #expect(rows.first?.categorySource == .mcc)
        #expect(rows.first?.needsReview == false)
    }
}
