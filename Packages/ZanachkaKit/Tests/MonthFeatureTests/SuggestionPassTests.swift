import Domain
import Foundation
import Intelligence
import MonthFeature
import Store
import Testing

private final class PickingModel: LanguageModel, @unchecked Sendable {
    let calls = Counter()
    func writes(in locale: Locale) -> Bool { true }
    func pick(_ prompt: String, instructions: String, choices: [String]) async throws -> String {
        calls.hit()
        return "Household"
    }
    func recap(_ prompt: String, instructions: String, ids: [String]) async throws -> RecapNotes {
        RecapNotes(headline: nil, order: [])
    }
}

@MainActor @Suite struct SuggestionPassTests {
    let now = Date(timeIntervalSince1970: 1_796_000_000)

    func store() throws -> Store {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a")])
        try s.save(transactions: [("1", "IKEA"), ("2", "IKEA"), ("3", "Uber")].map {
            BankTransaction(id: $0.0, accountID: "a", occurredAt: now.addingTimeInterval(-3600), description: $0.1, amountMinor: -10_000, currency: "UAH")
        })
        return s
    }

    func waitFor(_ done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func asksOncePerMerchantStoresTheAnswersAndNeverRerunsThem() async throws {
        let s = try store()
        let model = PickingModel()
        let month = MonthModel(store: s, intelligence: Intelligence(model: model), now: now)
        await month.reload()
        try await waitFor { month.suggestions.count == 3 }
        #expect(month.suggestions["1"] == .category("household") && month.suggestions["3"] == .category("household"))
        #expect(model.calls.count == 2)
        #expect(try s.aiSuggestions().count == 3)

        // A relaunch opens the cards ready, with no question to the model.
        let again = PickingModel()
        let relaunched = MonthModel(store: s, intelligence: Intelligence(model: again), now: now)
        await relaunched.reload()
        try await waitFor { relaunched.suggestions.count == 3 }
        #expect(relaunched.suggestions.count == 3)
        #expect(again.calls.count == 0)
    }

    @Test func aNewRowFromAKnownMerchantTakesTheSameAnswer() async throws {
        let s = try store()
        let model = PickingModel()
        let month = MonthModel(store: s, intelligence: Intelligence(model: model), now: now)
        await month.reload()
        try await waitFor { month.suggestions.count == 3 }
        try s.save(transactions: [
            BankTransaction(id: "4", accountID: "a", occurredAt: now, description: "IKEA", amountMinor: -5_000, currency: "UAH")
        ])
        await month.reload()
        try await waitFor { month.suggestions.count == 4 }
        #expect(month.suggestions["4"] == .category("household"))
        #expect(model.calls.count == 2)
    }

    @Test func turningItOffClearsTheStoredAnswers() async throws {
        let s = try store()
        let month = MonthModel(store: s, intelligence: Intelligence(model: PickingModel()), now: now)
        await month.reload()
        try await waitFor { month.suggestions.count == 3 }
        month.useIntelligence(nil)
        try await waitFor { (try? s.aiSuggestions().isEmpty) == true }
        #expect(try s.aiSuggestions().isEmpty)
        #expect(month.suggestions.isEmpty)
    }
}
