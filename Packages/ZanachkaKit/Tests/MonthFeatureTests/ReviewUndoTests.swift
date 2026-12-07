import Foundation
import Store
import Testing

@testable import MonthFeature

@MainActor @Suite struct ReviewUndoTests {
    @Test func undoTakesBackActionsLatestFirstWithNoTimeLimit() async throws {
        let now = try Date("2026-09-25T12:00:00Z", strategy: .iso8601)
        let month = MonthModel(store: try .sample(now: now), now: now)
        await month.reload()
        let ids = try #require(month.overview?.review.map(\.id))
        try #require(ids.count >= 2)

        await month.sort("groceries", for: ids[0])
        await month.later(ids[1])
        #expect(month.overview?.review.map(\.id).contains(ids[0]) == false)
        #expect(month.overview?.review.last?.id == ids[1])

        await month.undoReview()
        #expect(month.reviewed.count == 1)
        await month.undoReview()
        #expect(month.reviewed.isEmpty)
        #expect(month.overview?.review.map(\.id) == ids)
        await month.undoReview()
        #expect(month.overview?.review.map(\.id) == ids)
    }
}
