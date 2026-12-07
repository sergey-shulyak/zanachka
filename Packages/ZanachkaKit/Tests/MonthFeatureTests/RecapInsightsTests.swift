import Foundation
import Intelligence
@testable import MonthFeature
import Store
import Testing

private final class RecapModel: LanguageModel, @unchecked Sendable {
    let recaps = Counter()
    func writes(in locale: Locale) -> Bool { true }
    func pick(_ prompt: String, instructions: String, choices: [String]) async throws -> String { "Groceries" }
    func recap(_ prompt: String, instructions: String, ids: [String]) async throws -> RecapNotes {
        recaps.hit()
        return RecapNotes(headline: ["First", "Second", "Third"][min(recaps.count, 3) - 1], order: [])
    }
}

@MainActor @Suite struct RecapInsightsTests {
    let now = try! Date("2026-09-25T12:00:00Z", strategy: .iso8601)

    func settle(_ month: MonthModel) async throws {
        for _ in 0..<200 where month.summarizing { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func writesOnlyWhenAskedAndKeepsItAcrossReloadAndMonthSwitch() async throws {
        let model = RecapModel()
        let month = MonthModel(store: try .sample(now: now), intelligence: Intelligence(model: model), now: now)
        await month.reload()
        try await Task.sleep(for: .milliseconds(100))
        #expect(month.recapNotes == nil && model.recaps.count == 0)

        month.summarize()
        try await settle(month)
        #expect(month.recapNotes?.headline == "First")

        await month.reload()
        let current = month.month
        await month.show(current.shifted(-1))
        #expect(month.recapNotes == nil)
        await month.show(current)
        #expect(month.recapNotes?.headline == "First")
        #expect(model.recaps.count == 1)

        month.summarize()
        try await settle(month)
        #expect(month.recapNotes?.headline == "Second")
    }

    @Test func syncRewritesOnlyWhenItBringsNewRows() async throws {
        let model = RecapModel()
        let store = try Store.sample(now: now)
        let brings = Counter()
        let now = now
        let month = MonthModel(
            store: store,
            sync: { _ in
                guard brings.count > 0 else { return }
                let cash = try store.holdings().first { $0.currency == "UAH" }!
                try store.addManualEntry(from: cash.id, description: "Fake Kiosk", amountMinor: 50_000, categoryKey: "groceries", at: now)
            },
            intelligence: Intelligence(model: model), now: now)
        await month.reload()
        month.summarize()
        try await settle(month)

        await month.refresh()
        try await settle(month)
        #expect(model.recaps.count == 1)

        brings.hit()
        await month.refresh()
        try await settle(month)
        #expect(model.recaps.count == 2)
        #expect(month.recapNotes?.headline == "Second")
    }
}
