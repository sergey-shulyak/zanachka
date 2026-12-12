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

    @Test func updateNoteShowsNoFirstSyncNoteForOlderMonths() {
        let month = MonthKey(year: 2026, month: 10)
        #expect(UpdateNote.lineCount(synced: nil, progress: SyncProgress(stage: .history(month)), restingStale: false) == 2)
        #expect(UpdateNote.lineCount(synced: nil, progress: SyncProgress(stage: .older(month)), restingStale: false) == 1)
    }
}
