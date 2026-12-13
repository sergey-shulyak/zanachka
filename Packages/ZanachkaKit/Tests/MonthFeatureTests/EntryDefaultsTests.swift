import DesignSystem
import Domain
@testable import MonthFeature
import Testing

@MainActor @Suite struct EntryDefaultsTests {
    typealias Sheet = ManualEntrySheet

    @Test func defaultCategoryIsTheLastOneForTheKindElseTheGenericOne() {
        #expect(Sheet.defaultCategory(for: .expense, last: "groceries") == "groceries")
        #expect(Sheet.defaultCategory(for: .expense, last: nil) == "other")
        #expect(Sheet.defaultCategory(for: .income, last: "salary") == "salary")
        #expect(Sheet.defaultCategory(for: .income, last: nil) == "otherIncome")
        #expect(Sheet.defaultCategory(for: .income, last: "groceries") == "otherIncome")
        #expect(Sheet.defaultCategory(for: .expense, last: "salary") == "other")
        #expect(Sheet.defaultCategory(for: .transfer, last: "groceries") == nil)
    }

    @Test func aStartingSyncTakesNoRoomSoTheListKeepsItsPlace() {
        let month = MonthKey(year: 2026, month: 10)
        for stage in [SyncStage.starting, .recent, .older(month)] {
            for stale in [false, true] {
                let resting = UpdateNote.lineCount(synced: .now, progress: nil, restingStale: stale)
                #expect(UpdateNote.lineCount(synced: .now, progress: SyncProgress(stage: stage), restingStale: stale) == resting)
            }
        }
        #expect(UpdateNote.lineCount(synced: .now, progress: SyncProgress(stage: .history(month)), restingStale: false) == 1)
    }
}
