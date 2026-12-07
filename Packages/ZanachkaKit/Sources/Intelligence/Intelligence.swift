import Domain
import Foundation
import FoundationModels

/// What the model proposes for a payment that corrections, rules and the merchant map left open.
public enum Suggestion: Sendable, Equatable {
    case category(String)
    case withdrawal
}

/// The language model seen by `Intelligence`; tests pass a fake.
public protocol LanguageModel: Sendable {
    func writes(in locale: Locale) -> Bool
    /// One of `choices`.
    func pick(_ prompt: String, instructions: String, choices: [String]) async throws -> String
    /// A headline and `ids` in reading order, as the model wrote them, unchecked.
    func recap(_ prompt: String, instructions: String, ids: [String]) async throws -> RecapNotes
}

/// Which way the month's spending goes against the usual.
public enum RecapDirection: String, Sendable, CaseIterable {
    case more, less, usual
}

/// What the model adds to the recap: a headline and the reading order; the numbers are the app's.
public struct RecapNotes: Sendable, Equatable {
    public var headline: String?
    /// Recap item ids, most worth knowing first.
    public var order: [String]
    /// From the model: the direction its headline describes. From `Intelligence.recap`: the app's own, from the pace or
    /// total; with no headline the view words it as a fixed line.
    public var direction: RecapDirection?

    public init(headline: String?, order: [String], direction: RecapDirection? = nil) {
        self.headline = headline
        self.order = order
        self.direction = direction
    }
}

/// Whether this device can run Apple Intelligence, and the user's choice to use it.
public enum AppleIntelligence {
    /// Kept on this device only, off until the user turns it on.
    public static let settingKey = "zanachka.appleIntelligence"

    public enum Support: Sendable { case available, turnedOff, notReady, notEligible }

    public static var support: Support {
        switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(.deviceNotEligible): .notEligible
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        case .unavailable: .notReady
        }
    }
}

public struct Intelligence: Sendable {
    let model: any LanguageModel

    public init(model: any LanguageModel) { self.model = model }

    /// The on-device model, or nil where Apple Intelligence is off or missing; the app then works without it.
    public static func onDevice() -> Intelligence? {
        let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        guard case .available = model.availability else { return nil }
        return Intelligence(model: OnDeviceModel(model: model))
    }

    // MARK: Categories

    /// English names with hints, which scored 19 of 20 in an early on-device test; mapped back to keys.
    static let choices: [(key: String?, name: String, hint: String)] = [
        ("groceries", "Groceries", "supermarkets, food shops"),
        ("eatingOut", "Eating out", "cafes, restaurants, coffee, delivery"),
        ("transport", "Transport", "taxi, trains, fuel, parking"),
        ("rent", "Rent", "rent of a flat or house"),
        ("utilities", "Home & utilities", "electricity, mobile, internet"),
        ("household", "Household", "home goods, cleaning, repairs"),
        ("personalCare", "Beauty", "hairdresser, cosmetics"),
        ("shopping", "Shopping", "online shops, electronics, parcels"),
        ("clothing", "Clothing", "clothes, shoes"),
        ("health", "Health", "pharmacy, doctors, dentist"),
        ("sport", "Sport", "gym, sport clubs, sport goods"),
        ("entertainment", "Entertainment", "cinema, events, games"),
        ("hobbies", "Hobbies", "books, music, crafts, toys"),
        ("subscriptions", "Subscriptions", "streaming video and music, apps, cloud storage, software paid monthly"),
        ("pets", "Pets", "pet shop, vet"),
        ("gifts", "Gifts", "flowers, presents"),
        ("charity", "Charity", "donations, charity funds"),
        ("taxes", "Taxes", "taxes, state fees"),
        (nil, "Withdrawal", "cash taken out at an ATM or a cash desk"),
        ("other", "Other", "none of the above, or a person's name"),
    ]

    /// The built-in choices, then the user's categories by name (before Other); a name already taken is left out, so every answer maps back to one key.
    static func choices(custom: [CustomCategoryInfo]) -> [(key: String?, name: String, hint: String)] {
        var taken = Set(choices.map { $0.name.lowercased() })
        let own = custom.compactMap { c -> (key: String?, name: String, hint: String)? in
            let name = String(c.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            guard !name.isEmpty, taken.insert(name.lowercased()).inserted else { return nil }
            return (c.key, name, "the user's own category")
        }
        return choices.dropLast() + own + choices.suffix(1)
    }

    static let categoryInstructions = instructions(for: choices)

    static func instructions(for choices: [(key: String?, name: String, hint: String)]) -> String {
        "You sort card payments in Ukraine. Work out what the merchant sells, then pick the one best category.\nCategories:\n"
            + choices.map { "- \($0.name): \($0.hint)" }.joined(separator: "\n")
    }

    /// The user's recent choices as examples; generic, never sent anywhere. 20 short lines stay far below the 8192-token context.
    static func categoryInstructions(
        examples: [(merchant: String, categoryKey: String)], choices: [(key: String?, name: String, hint: String)] = Intelligence.choices
    ) -> String {
        let lines = examples.prefix(20).compactMap { example -> String? in
            guard let name = choices.first(where: { $0.key == example.categoryKey })?.name else { return nil }
            return "- \(example.merchant.prefix(40)): \(name)"
        }
        let base = instructions(for: choices)
        return lines.isEmpty ? base : base + "\nThe user sorted these before:\n" + lines.joined(separator: "\n")
    }

    static func categoryPrompt(description: String, mcc: Int?) -> String {
        var prompt = "Merchant: \(description)"
        if let label = mcc.flatMap({ MerchantType.labels[$0] }) { prompt += "\nBank merchant type: \(label)" }
        return prompt
    }

    /// nil when the model has nothing better than "Other" or fails. One merchant per prompt: one prompt with every merchant
    /// was no more accurate and fails for all of them at once.
    /// `custom` are the user's categories, offered by name as extra choices.
    public func suggest(
        description: String, mcc: Int?, examples: [(merchant: String, categoryKey: String)] = [], custom: [CustomCategoryInfo] = []
    ) async -> Suggestion? {
        let choices = Self.choices(custom: custom)
        let picked = try? await model.pick(
            Self.categoryPrompt(description: description, mcc: mcc), instructions: Self.categoryInstructions(examples: examples, choices: choices),
            choices: choices.map(\.name))
        guard let choice = choices.first(where: { $0.name == picked }) else { return nil }
        switch choice.key {
        case nil: return .withdrawal
        case "other": return nil
        case let key?: return .category(key)
        }
    }

    // MARK: Recap

    static func recapInstructions(language: String) -> String {
        """
        You look over one person's month of spending for their finance app. Insights follow, one per line, each starting with its id.
        direction: whether overall spending is above usual, below usual or about usual, exactly as the overall line says.
        headline: one calm sentence of at most 10 words on how the month is going, naming what stands out most. It must agree with direction.
        order: every id, the one most worth knowing first.
        Never write a number, amount, percentage or currency, in digits or in words: the app shows them next to your text.
        Don't repeat an insight word for word. No advice about investing or taxes, no greetings, no markdown. Write in \(language).
        """
    }

    /// Whole percent of change against the usual; within 10% counts as about usual, as the recap view rounds it.
    static func change(_ minor: Int, _ usual: Int) -> Int {
        let p = Int((Double(minor - usual) * 100 / Double(max(usual, 1))).rounded())
        return abs(p) < 10 ? 0 : p
    }

    /// A size band the model can't turn into a number: slightly under 25%, clearly under 50%, well from there.
    static func band(_ minor: Int, _ usual: Int) -> String {
        let p = change(minor, usual)
        let size = switch abs(p) { case 0: ""; case ..<25: "slightly "; case ..<50: "clearly "; default: "well " }
        return p == 0 ? "about usual" : "\(size)\(p > 0 ? "above" : "below") usual"
    }

    /// The month's direction and whether it is clearly so (25% or more), from the pace or the total.
    static func direction(_ items: [RecapItem]) -> (direction: RecapDirection, strong: Bool)? {
        for item in items {
            switch item.kind {
            case .pace(let minor, let usual), .total(let minor, let usual):
                let p = change(minor, usual)
                return (p == 0 ? .usual : p > 0 ? .more : .less, abs(p) >= 25)
            default: continue
            }
        }
        return nil
    }

    /// Qualitative facts only: with no amounts the model has nothing to compare, so it can't get a direction backwards.
    /// Merchant names stay out; the item names the category instead.
    static func recapPrompt(_ items: [RecapItem], custom: [CustomCategoryInfo] = []) -> String {
        let name = { (key: String) in
            choices.first { $0.key == key }?.name ?? custom.first { $0.key == key }?.name ?? (CustomCategories.isCustom(key) ? "Other" : key)
        }
        let category = { (key: String?) in key.map { " in \(name($0))" } ?? "" }
        return items.map { item in
            let fact: String
            switch item.kind {
            case .pace(let minor, let usual): fact = "Overall spending so far: \(band(minor, usual)) by this day of the month."
            case .total(let minor, let usual): fact = "Overall spending this month: \(band(minor, usual)) for a whole month."
            case .kept(let income, let spent):
                let share = income > 0 ? (income - spent) * 100 / income : 0
                fact = income < spent ? "Spent more than the income." : share >= 50 ? "Kept most of the income." : share >= 20 ? "Kept some of the income." : "Kept a little of the income."
            case .above(let key, let minor, let usual): fact = "\(name(key)): \(band(minor, usual))."
            case .below(let key, let minor, let usual): fact = "\(name(key)): \(band(minor, usual))."
            case .due: fact = "Some regular payments are still due this month."
            case .budget(let key, let minor, let budget, let left):
                let what = key.map(name) ?? "All spending"
                let when = left.map { $0 >= 10 ? ", with much of the month left" : ", near the end of the month" } ?? ""
                fact = minor > budget ? "\(what): over its monthly budget." : "\(what): close to its monthly budget\(when)."
            case .budgetPace(let key, _, _): fact = "\(key.map(name) ?? "All spending"): on pace to go over its monthly budget."
            case .drivers(let keys, let more):
                fact = "Most of the \(more ? "rise" : "drop") against usual is in \(keys.map(name).joined(separator: " and "))."
            case .bigPurchase(let key, _, _): fact = "\(name(key)): one payment far bigger than a usual one there."
            case .newRegular(_, let key, _): fact = "A new regular payment started\(category(key))."
            case .regularChanged(_, let key, let minor, let before):
                fact = "A regular payment\(category(key)) now costs \(minor > before ? "more" : "less") than before."
            case .bills(let due, let left):
                fact = due > left
                    ? "Regular payments still due are more than the income not spent yet."
                    : "Regular payments still due take most of the income not spent yet."
            case .visits(_, let key, _, _): fact = "One merchant\(category(key)) was visited many times this month."
            case .incomeTiming(let days, let pending):
                fact = pending ? "Regular income is later than usual and has not come yet." : "Regular income came \(days < 0 ? "earlier" : "later") than usual."
            }
            return "\(item.id): \(fact)"
        }.joined(separator: "\n")
    }

    /// Words that give a headline's direction, en and uk; matched whole, lowercased.
    static let moreWords: Set<String> = [
        "more", "over", "higher", "pricier", "above", "costlier", "bigger", "heavier", "overspent", "overspending", "exceeded",
        "increased", "rising", "rose", "steeper",
        "більше", "більші", "більший", "більша", "більшими", "вище", "вищі", "вищий", "вища", "дорожче", "дорожчий", "дорожча",
        "дорожчі", "понад", "перевищено", "перевищили", "перевищує", "перевищення", "зросли", "зросла", "зріс", "зростають",
    ]
    static let lessWords: Set<String> = [
        "less", "under", "lower", "calmer", "below", "cheaper", "lighter", "fewer", "smaller", "quieter", "decreased", "reduced",
        "saved", "down",
        "менше", "менші", "менший", "менша", "меншими", "нижче", "нижчі", "нижчий", "нижча", "дешевше", "дешевший", "дешевша",
        "дешевші", "спокійніше", "спокійніший", "спокійніша", "спокійніші", "скоротилися", "скоротились", "зменшилися",
        "зменшились", "заощадили", "економніше",
    ]

    /// True when the headline points the other way from the app's own pace or total: by the direction the model gave
    /// with it, or by its words when they point one way only. A clear rise or drop also rejects "about usual".
    static func contradicts(_ headline: String, claimed: RecapDirection?, actual: RecapDirection, strong: Bool) -> Bool {
        let words = Set(headline.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init))
        let up = !words.isDisjoint(with: moreWords), down = !words.isDisjoint(with: lessWords)
        switch actual {
        case .more: return claimed == .less || (strong && claimed == .usual) || (down && !up)
        case .less: return claimed == .more || (strong && claimed == .usual) || (up && !down)
        case .usual: return claimed != nil && claimed != .usual && up != down
        }
    }

    static let numberWords: Set<String> = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty",
        "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "billion", "percent", "half",
        "double", "twice", "triple", "dozen", "uah", "hryvnia", "hryvnias",
    ]

    /// nil for text that is empty, too long, or carries a number in any form: the model must not state amounts.
    static func clean(_ text: String?, maxWords: Int) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
            !text.contains(where: { $0.isNumber || $0.isCurrencySymbol || $0 == "%" })
        else { return nil }
        let words = text.lowercased().split { !$0.isLetter && $0 != "'" }
        guard words.count <= maxWords, !words.contains(where: { numberWords.contains(String($0)) }) else { return nil }
        return text
    }

    /// A headline and the reading order, or nil where the model can't write in `locale`.
    public func recap(_ items: [RecapItem], locale: Locale, custom: [CustomCategoryInfo] = []) async -> RecapNotes? {
        guard !items.isEmpty, model.writes(in: locale) else { return nil }
        let language = Locale(identifier: "en").localizedString(forLanguageCode: locale.language.languageCode?.identifier ?? "en") ?? "English"
        guard let raw = try? await model.recap(Self.recapPrompt(items, custom: custom), instructions: Self.recapInstructions(language: language), ids: items.map(\.id))
        else { return nil }
        var seen: Set<String> = []
        let order = raw.order.filter { id in items.contains { $0.id == id } && seen.insert(id).inserted }
        let actual = Self.direction(items)
        var headline = Self.clean(raw.headline, maxWords: 14)
        if let text = headline, let actual, Self.contradicts(text, claimed: raw.direction, actual: actual.direction, strong: actual.strong) {
            headline = nil
        }
        // A dropped headline leaves the app's own direction for the view to word; without one there is nothing to show.
        guard headline != nil || actual != nil else { return nil }
        return RecapNotes(headline: headline, order: order, direction: actual?.direction)
    }
}

struct OnDeviceModel: LanguageModel {
    let model: SystemLanguageModel

    func writes(in locale: Locale) -> Bool { model.supportsLocale(locale) }

    func pick(_ prompt: String, instructions: String, choices: [String]) async throws -> String {
        // A bare top-level enum scored 0 of 20 in an early on-device test; the "sells" field first is what made it work.
        let schema = try GenerationSchema(
            root: DynamicGenerationSchema(
                name: "Answer",
                properties: [
                    .init(name: "sells", description: "What the merchant sells, in English, max 5 words", schema: DynamicGenerationSchema(type: String.self)),
                    .init(name: "category", schema: DynamicGenerationSchema(name: "Category", anyOf: choices)),
                ]),
            dependencies: [])
        let session = LanguageModelSession(model: model, instructions: instructions)
        let response = try await session.respond(to: prompt, schema: schema, options: GenerationOptions(samplingMode: .greedy))
        return try response.content.value(String.self, forProperty: "category")
    }

    func recap(_ prompt: String, instructions: String, ids: [String]) async throws -> RecapNotes {
        let schema = try GenerationSchema(
            root: DynamicGenerationSchema(
                name: "Recap",
                properties: [
                    // First, so the headline is written after the model has said which way the month goes.
                    .init(
                        name: "direction", description: "Overall spending against usual",
                        schema: DynamicGenerationSchema(name: "Direction", anyOf: Array(Self.directions.keys).sorted())),
                    .init(name: "headline", description: "At most 10 words, no numbers", schema: DynamicGenerationSchema(type: String.self)),
                    .init(
                        name: "order",
                        schema: DynamicGenerationSchema(
                            arrayOf: DynamicGenerationSchema(name: "InsightID", anyOf: ids), minimumElements: 0, maximumElements: ids.count)),
                ]),
            dependencies: [])
        let session = LanguageModelSession(model: model, instructions: instructions)
        let content = try await session.respond(to: prompt, schema: schema, options: GenerationOptions(samplingMode: .greedy)).content
        return RecapNotes(
            headline: try content.value(String.self, forProperty: "headline"), order: try content.value([String].self, forProperty: "order"),
            direction: (try? content.value(String.self, forProperty: "direction")).flatMap { Self.directions[$0] })
    }

    static let directions: [String: RecapDirection] = ["above usual": .more, "below usual": .less, "about usual": .usual]
}
