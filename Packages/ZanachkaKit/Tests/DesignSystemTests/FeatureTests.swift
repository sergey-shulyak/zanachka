import Foundation
import Testing

@testable import DesignSystem

@Suite struct FeatureTests {
    private func defaults() -> UserDefaults {
        let name = "features-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        return suite
    }

    @Test func anUpdateKeepsEverythingThatShowedBefore() {
        #expect(Feature.shown(in: defaults()) == [.upcoming, .debts, .savings, .investments])
    }

    @Test func anUpdateKeepsTheSavedTaxesSwitch() {
        let d = defaults()
        d.set(true, forKey: "zanachka.fopTaxes")
        #expect(Feature.shown(in: d) == Set(Feature.allCases))
    }

    @Test func onboardingStartsWithUpcomingAndSavings() {
        #expect(Set(Feature.allCases.filter(\.isRecommended)) == [.upcoming, .savings])
    }

    @Test func hidingATabHidesWhatIsInItAndKeepsItsSwitches() {
        let d = defaults()
        d.set(true, forKey: Feature.taxes.key)
        d.set(false, forKey: Feature.upcoming.key)
        #expect(Feature.shown(in: d) == [.savings, .investments])
        d.set(true, forKey: Feature.upcoming.key)
        #expect(Feature.shown(in: d).isSuperset(of: [.debts, .taxes]))
    }

    @Test func everyFeatureHasItsTexts() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/DesignSystem/Features.xcstrings")
        let catalog = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let keys = try #require(catalog["strings"] as? [String: Any]).keys
        #expect(Set(keys) == Set(Feature.allCases.flatMap { ["feature.\($0.rawValue)", "feature.\($0.rawValue).note"] }))
    }
}
