import Foundation

public struct LabelledRow: RuleTarget, Sendable {
    public var id: String
    public var accountID: String
    public var description: String
    public var counterparty: String?
    public var counterIban: String?
    public var mcc: Int?
    public var amountMinor: Int
    public var kind: Kind
    public var categoryKey: String?

    public init(
        id: String, accountID: String, description: String, counterparty: String? = nil, counterIban: String? = nil,
        mcc: Int? = nil, amountMinor: Int, kind: Kind, categoryKey: String?
    ) {
        self.id = id
        self.accountID = accountID
        self.description = description
        self.counterparty = counterparty
        self.counterIban = counterIban
        self.mcc = mcc
        self.amountMinor = amountMinor
        self.kind = kind
        self.categoryKey = categoryKey
    }
}

public struct RuleSuggestion: Sendable, Equatable {
    public enum Target: Sendable, Hashable {
        case category(String)
        case transfer

        var key: String {
            switch self {
            case .transfer: "transfer"
            case .category(let key): "c\(key)"
            }
        }
    }

    public var key: String
    /// The row the rule is created from.
    public var transactionID: String
    public var description: String
    public var pattern: String
    public var sign: Sign
    public var target: Target
    public var count: Int
}

private func target(of t: LabelledRow) -> RuleSuggestion.Target? {
    t.kind == .transfer ? .transfer : t.categoryKey.map { .category($0) }
}

/// Descriptions the user fixed by hand at least `min` times, always the same way,
/// that no rule already sends there.
public func suggestRules(
    _ labelled: [LabelledRow], rules: [RuleSpec], accounts: [AccountInfo], dismissed: Set<String>, min: Int = 2
) -> [RuleSuggestion] {
    let byID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var order: [String] = []
    var groups: [String: [LabelledRow]] = [:]
    for t in labelled where target(of: t) != nil {
        let key = "\(Sign(amountMinor: t.amountMinor).rawValue)|\(t.description.trimmed.lowercased())"
        if groups[key] == nil { order.append(key) }
        groups[key, default: []].append(t)
    }
    var out: [RuleSuggestion] = []
    for group in order {
        let rows = groups[group]!
        if rows.count < min { continue }
        if Set(rows.compactMap(target(of:))).count > 1 { continue }
        let target = target(of: rows[0])!
        let key = "\(group)|\(target.key)"
        if dismissed.contains(key) { continue }
        let covered = rows.allSatisfy { r in
            guard let rule = findRule(rules, r, account: byID[r.accountID]) else { return false }
            switch target {
            case .transfer: return rule.setsKind == .transfer
            case .category(let c): return rule.setsCategoryKey == c
            }
        }
        if covered { continue }
        let sample = rows[0]
        out.append(
            RuleSuggestion(
                key: key, transactionID: sample.id, description: sample.description.trimmed,
                pattern: "^\(escapeRegex(sample.description.trimmed))$", sign: Sign(amountMinor: sample.amountMinor),
                target: target, count: rows.count))
    }
    return out.enumerated().sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }.map(\.element)
}
