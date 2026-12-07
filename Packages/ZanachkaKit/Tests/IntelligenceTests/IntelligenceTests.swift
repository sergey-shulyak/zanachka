import Domain
import Foundation
import Testing

@testable import Intelligence

private struct FakeModel: LanguageModel {
    var answer = "Groceries"
    var notes = RecapNotes(headline: nil, order: [])
    var locales: Set<String> = ["en"]
    var fails = false

    func writes(in locale: Locale) -> Bool { locales.contains(locale.language.languageCode?.identifier ?? "") }

    func pick(_ prompt: String, instructions: String, choices: [String]) async throws -> String {
        if fails { throw CancellationError() }
        #expect(choices.contains(answer))
        return answer
    }

    func recap(_ prompt: String, instructions: String, ids: [String]) async throws -> RecapNotes { notes }
}

private let items = recapItems(
    spent: 1_500_000, income: 2_500_000, categories: [("groceries", 1_000_000), ("other", 500_000)],
    past: [
        .init(spentMinor: 1_000_000, spentByDayMinor: 0, categories: ["groceries": 400_000]),
        .init(spentMinor: 1_000_000, spentByDayMinor: 0, categories: ["groceries": 400_000]),
    ],
    day: nil, due: nil)
private let en = Locale(identifier: "en_US")

@Suite struct IntelligenceTests {
    @Test func mapsTheModelsChoiceToACategoryKey() async {
        let ai = Intelligence(model: FakeModel(answer: "Eating out"))
        #expect(await ai.suggest(description: "Пузата хата", mcc: 5812) == .category("eatingOut"))
    }

    @Test func suggestsAWithdrawal() async {
        let ai = Intelligence(model: FakeModel(answer: "Withdrawal"))
        #expect(await ai.suggest(description: "Банкомат", mcc: 6011) == .withdrawal)
    }

    @Test func otherOrAFailureSuggestsNothing() async {
        #expect(await Intelligence(model: FakeModel(answer: "Other")).suggest(description: "Олександра К.", mcc: nil) == nil)
        #expect(await Intelligence(model: FakeModel(fails: true)).suggest(description: "Сільпо", mcc: nil) == nil)
    }

    @Test func promptCarriesTheMerchantTypeLabel() {
        #expect(Intelligence.categoryPrompt(description: "Сільпо", mcc: 5411) == "Merchant: Сільпо\nBank merchant type: grocery store")
        #expect(Intelligence.categoryPrompt(description: "Сільпо", mcc: 1) == "Merchant: Сільпо")
    }

    @Test func everyChoiceButWithdrawalIsAnExpenseKey() {
        for key in Intelligence.choices.compactMap(\.key) { #expect(BuiltInCategory.types[key] == .expense) }
    }

    @Test func recapPromptListsEveryInsightByID() {
        let lines = Intelligence.recapPrompt(items).split(separator: "\n")
        #expect(lines.count == items.count)
        #expect(lines.first == "total: Overall spending this month: well above usual for a whole month.")
        #expect(lines.contains("above.groceries: Groceries: well above usual."))
    }

    @Test func recapPromptCarriesNoAmountsNorMerchantNames() {
        let all: [RecapItem] = [
            .init(id: "pace", kind: .pace(minor: 520_000, usualMinor: 2_000_000)),
            .init(id: "regular", kind: .newRegular(name: "Streamly", key: "subscriptions", minor: 19_900)),
            .init(id: "visits", kind: .visits(name: "Green Basket", key: "groceries", count: 6, minor: 300_000)),
            .init(id: "bills", kind: .bills(dueMinor: 300_000, leftMinor: 200_000)),
            .init(id: "income", kind: .incomeTiming(days: -4, pending: false)),
        ]
        let prompt = Intelligence.recapPrompt(all)
        let digits = prompt.contains { $0.isNumber }
        #expect(!digits)
        #expect(!prompt.contains("Streamly") && !prompt.contains("Green Basket"))
        #expect(prompt.hasPrefix("pace: Overall spending so far: well below usual by this day of the month."))
        #expect(prompt.contains("regular: A new regular payment started in Subscriptions."))
    }

    @Test func bandsSizeTheChange() {
        #expect(Intelligence.band(105, 100) == "about usual")
        #expect(Intelligence.band(115, 100) == "slightly above usual")
        #expect(Intelligence.band(70, 100) == "clearly below usual")
        #expect(Intelligence.band(26, 100) == "well below usual")
    }

    @Test func keepsKnownIDsOnceInTheModelsOrder() async {
        let raw = RecapNotes(headline: "Groceries took most of the month", order: ["kept", "made.up", "kept", "above.groceries"])
        let notes = await Intelligence(model: FakeModel(notes: raw)).recap(items, locale: en)
        #expect(notes?.headline == "Groceries took most of the month")
        #expect(notes?.order == ["kept", "above.groceries"])
    }

    @Test func dropsTextWithNumbersInAnyForm() {
        #expect(Intelligence.clean("Spent 12 421 this month", maxWords: 14) == nil)
        #expect(Intelligence.clean("Total was twelve thousand four hundred", maxWords: 14) == nil)
        #expect(Intelligence.clean("Groceries took half the month", maxWords: 14) == nil)
        #expect(Intelligence.clean("Over ₴ budget", maxWords: 14) == nil)
        #expect(Intelligence.clean("Way above 50%", maxWords: 14) == nil)
        #expect(Intelligence.clean("A long note that goes on and on well past the limit", maxWords: 8) == nil)
        #expect(Intelligence.clean("  A calm month overall ", maxWords: 14) == "A calm month overall")
    }

    @Test func aHeadlineWithANumberLeavesTheAppsDirection() async {
        let raw = RecapNotes(headline: "You spent fifteen thousand", order: ["total"])
        #expect(await Intelligence(model: FakeModel(notes: raw)).recap(items, locale: en) == RecapNotes(headline: nil, order: ["total"], direction: .more))
        let quiet = [RecapItem(id: "kept", kind: .kept(incomeMinor: 100_000, spentMinor: 50_000))]
        #expect(await Intelligence(model: FakeModel(notes: raw)).recap(quiet, locale: en) == nil)
    }

    @Test func writesNothingInAnUnsupportedLanguage() async {
        let raw = RecapNotes(headline: "A calm month", order: [])
        #expect(await Intelligence(model: FakeModel(notes: raw)).recap(items, locale: Locale(identifier: "uk_UA")) == nil)
    }
}

/// The device report: spending 74% under the usual pace, headline "Spent far more than usual".
@Suite struct RecapConsistencyTests {
    let less = [
        RecapItem(id: "pace", kind: .pace(minor: 520_000, usualMinor: 2_000_000)),
        RecapItem(id: "above.groceries", kind: .above(key: "groceries", minor: 400_000, usualMinor: 200_000)),
    ]
    let uk = Locale(identifier: "uk_UA")

    func recap(_ headline: String, _ direction: RecapDirection?, locale: Locale = Locale(identifier: "en_US")) async -> RecapNotes? {
        let model = FakeModel(notes: RecapNotes(headline: headline, order: ["above.groceries"], direction: direction), locales: ["en", "uk"])
        return await Intelligence(model: model).recap(less, locale: locale)
    }

    @Test func anInvertedHeadlineIsDroppedForTheAppsDirection() async {
        let notes = await recap("Spent far more than usual", nil)
        #expect(notes == RecapNotes(headline: nil, order: ["above.groceries"], direction: .less))
        #expect(await recap("A pricier month so far", .less)?.headline == nil)
        #expect(await recap("Groceries lead a busy month", .more)?.headline == nil)
    }

    @Test func aConsistentHeadlineIsKept() async {
        #expect(await recap("A calmer month, though groceries ran higher", .less)?.headline == "A calmer month, though groceries ran higher")
        #expect(await recap("Spending well under the usual pace", .less)?.headline == "Spending well under the usual pace")
        #expect(await recap("Groceries stand out this month", nil)?.direction == .less)
        #expect(await recap("Groceries stand out this month", nil)?.headline == "Groceries stand out this month")
    }

    @Test func ukrainianHeadlinesAreCheckedToo() async {
        #expect(await recap("Витрачено значно більше, ніж зазвичай", nil, locale: uk)?.headline == nil)
        #expect(await recap("Витрати помітно менші, ніж зазвичай", .less, locale: uk)?.headline == "Витрати помітно менші, ніж зазвичай")
    }

    @Test func aClearChangeRejectsAboutUsualButASlightOneDoesNot() {
        #expect(Intelligence.contradicts("A steady month", claimed: .usual, actual: .less, strong: true))
        #expect(!Intelligence.contradicts("A steady month", claimed: .usual, actual: .less, strong: false))
        #expect(Intelligence.contradicts("Spending is higher", claimed: .more, actual: .usual, strong: false))
        #expect(!Intelligence.contradicts("Spending is higher", claimed: .usual, actual: .usual, strong: false))
    }
}

@Suite struct CustomCategoryChoicesTests {
    let coffee = CustomCategoryInfo(key: "custom.c1", name: "Coffee", symbol: "cup.and.saucer.fill", family: "lifestyle")

    @Test func theUsersCategoriesComeBeforeOtherAndTakenNamesAreLeftOut() {
        let pets = CustomCategoryInfo(key: "custom.c2", name: " pets ", symbol: "pawprint.fill", family: "essentials")
        let names = Intelligence.choices(custom: [coffee, pets]).map(\.name)
        #expect(names.suffix(3) == ["Withdrawal", "Coffee", "Other"])
        #expect(names.filter { $0.lowercased().contains("pets") } == ["Pets"])
    }

    @Test func mapsTheirNameBackToTheirKey() async {
        let ai = Intelligence(model: FakeModel(answer: "Coffee"))
        #expect(await ai.suggest(description: "Coffee Lab", mcc: 5814, custom: [coffee]) == .category("custom.c1"))
    }

    @Test func examplesAndRecapUseTheirName() {
        let choices = Intelligence.choices(custom: [coffee])
        #expect(Intelligence.categoryInstructions(examples: [("Coffee Lab", "custom.c1")], choices: choices).hasSuffix("- Coffee Lab: Coffee"))
        let item = RecapItem(id: "above.custom.c1", kind: .above(key: "custom.c1", minor: 100_000, usualMinor: 50_000))
        #expect(Intelligence.recapPrompt([item], custom: [coffee]).contains("Coffee: well above usual."))
        #expect(Intelligence.recapPrompt([item]).contains("Other: well above usual."))
    }
}

@Suite struct CategoryExamplesTests {
    @Test func recentChoicesJoinTheInstructions() {
        let text = Intelligence.categoryInstructions(examples: [("YouTube", "subscriptions"), ("Uklon", "transport"), ("Rozetka", "installments")])
        #expect(text.hasSuffix("The user sorted these before:\n- YouTube: Subscriptions\n- Uklon: Transport"))
        #expect(Intelligence.categoryInstructions(examples: []) == Intelligence.categoryInstructions)
    }
}
