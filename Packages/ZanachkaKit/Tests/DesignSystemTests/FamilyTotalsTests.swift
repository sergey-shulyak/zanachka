@testable import DesignSystem
import Foundation
import Testing

@Suite struct FamilyTotalsTests {
    let geometry = RosetteGeometry(categories: [
        (key: "groceries", spentMinor: 300_00, previousMinor: 0),
        (key: "eatingOut", spentMinor: 100_00, previousMinor: 0),
        (key: "rent", spentMinor: 100_00, previousMinor: 0),
        (key: "charity", spentMinor: 0, previousMinor: 50_00),
    ])

    @Test func sumsSpendingPerFamilyInLobeOrder() {
        let totals = geometry.familyTotals
        #expect(totals.map(\.family) == [.essentials, .lifestyle])
        #expect(totals.map(\.spentMinor) == [400_00, 100_00])
    }

    @Test func sharesAddUpToOne() {
        let totals = geometry.familyTotals
        #expect(abs(totals[0].share - 0.8) < 1e-9)
        #expect(abs(totals.map(\.share).reduce(0, +) - 1) < 1e-9)
    }

    @Test func familyWithoutSpendingHasNoTotal() {
        #expect(geometry.total(of: .giving) == nil)
        #expect(geometry.total(of: .lifestyle)?.spentMinor == 100_00)
    }

    @Test func emptyMonthHasNoTotals() {
        #expect(RosetteGeometry(categories: []).familyTotals.isEmpty)
    }
}
