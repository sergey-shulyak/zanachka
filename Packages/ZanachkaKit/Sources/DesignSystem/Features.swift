import SwiftUI

/// The parts of the app a person can hide. Hiding keeps the data.
public enum Feature: String, CaseIterable, Sendable {
    case upcoming, debts, taxes, savings, investments

    /// Lives inside this one, so it shows only with it.
    public var parent: Feature? {
        switch self {
        case .upcoming, .savings: nil
        case .debts, .taxes: .upcoming
        case .investments: .savings
        }
    }

    /// The features that are tabs of their own; each heads a group of switches.
    public static let tabs = allCases.filter { $0.parent == nil }

    /// Taxes keeps the key it had before the other switches existed.
    public var key: String { self == .taxes ? "zanachka.fopTaxes" : "zanachka.feature.\(rawValue)" }

    /// Until a choice is saved: whoever set the app up before these switches keeps everything they could see.
    public var isOnUnlessChosen: Bool { self != .taxes }

    /// What onboarding starts with.
    public var isRecommended: Bool { parent == nil }

    public static func shown(_ isOn: (Feature) -> Bool) -> Set<Feature> {
        Set(allCases.filter { isOn($0) && ($0.parent.map(isOn) ?? true) })
    }

    public static func shown(in defaults: UserDefaults) -> Set<Feature> {
        shown { defaults.object(forKey: $0.key) == nil ? $0.isOnUnlessChosen : defaults.bool(forKey: $0.key) }
    }

    var title: Text { text("feature." + rawValue) }
    var note: Text { text("feature." + rawValue + ".note") }
    private func text(_ key: String) -> Text { Text(LocalizedStringKey(key), tableName: "Features", bundle: .module) }

    var icon: Image {
        switch self {
        case .upcoming: Image(systemName: "calendar.badge.clock")
        case .debts: Image(systemName: "person.2")
        case .taxes: Image(systemName: "building.columns")
        case .savings: Image.piggyBank
        case .investments: Image(systemName: "chart.line.uptrend.xyaxis")
        }
    }
}

extension EnvironmentValues {
    @Entry public var features: Set<Feature> = Set(Feature.allCases)
}

/// The saved switches; a view that holds it follows their changes.
public struct FeatureSettings: DynamicProperty {
    @AppStorage(Feature.upcoming.key) private var upcoming = Feature.upcoming.isOnUnlessChosen
    @AppStorage(Feature.debts.key) private var debts = Feature.debts.isOnUnlessChosen
    @AppStorage(Feature.taxes.key) private var taxes = Feature.taxes.isOnUnlessChosen
    @AppStorage(Feature.savings.key) private var savings = Feature.savings.isOnUnlessChosen
    @AppStorage(Feature.investments.key) private var investments = Feature.investments.isOnUnlessChosen

    public init() {}

    public var shown: Set<Feature> { Feature.shown { self[$0].wrappedValue } }

    public subscript(_ feature: Feature) -> Binding<Bool> {
        switch feature {
        case .upcoming: $upcoming
        case .debts: $debts
        case .taxes: $taxes
        case .savings: $savings
        case .investments: $investments
        }
    }
}

/// A tab's switch and, while it is on, those of the features inside it.
public struct FeatureToggles: View {
    let tab: Feature
    let isOn: (Feature) -> Binding<Bool>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ tab: Feature, isOn: @escaping (Feature) -> Binding<Bool>) {
        self.tab = tab
        self.isOn = isOn
    }

    public var body: some View {
        ForEach(Feature.allCases.filter { $0 == tab || $0.parent == tab && isOn(tab).wrappedValue }, id: \.self) { feature in
            Toggle(isOn: isOn(feature).animation(Motion.quick.unless(reduceMotion))) {
                HStack(spacing: 12) {
                    feature.icon
                        .foregroundStyle(Color.accent)
                        .frame(minWidth: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        feature.title.foregroundStyle(Color.ink)
                        feature.note.font(.footnote).foregroundStyle(Color.textSecondary)
                    }
                }
            }
            .tint(Color.accent)
        }
    }
}
