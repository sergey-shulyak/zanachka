import Foundation
import Intelligence
import MonthFeature
import Store
import Testing

private final class CountingModel: LanguageModel, @unchecked Sendable {
    let calls = Counter()
    func writes(in locale: Locale) -> Bool { true }
    func pick(_ prompt: String, instructions: String, choices: [String]) async throws -> String {
        calls.hit()
        return "Groceries"
    }
    func recap(_ prompt: String, instructions: String, ids: [String]) async throws -> RecapNotes {
        calls.hit()
        return RecapNotes(headline: "A calm month", order: [])
    }
}

@MainActor @Suite struct IntelligenceSettingTests {
    @Test func offAsksNothingAndDropsWhatTheModelProposed() async throws {
        let model = CountingModel()
        let now = try Date("2026-09-25T12:00:00Z", strategy: .iso8601)
        let month = MonthModel(store: try .sample(now: now), now: now)
        await month.reload()
        #expect(month.overview?.review.isEmpty == false)
        #expect(model.calls.count == 0)

        month.useIntelligence(Intelligence(model: model))
        month.summarize()
        for _ in 0..<200 where month.recapNotes == nil || month.suggestions.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!month.suggestions.isEmpty)
        #expect(month.recapNotes?.headline == "A calm month")

        month.useIntelligence(nil)
        #expect(month.suggestions.isEmpty && month.recapNotes == nil)
        let calls = model.calls.count
        await month.reload()
        #expect(model.calls.count == calls)
    }
}
