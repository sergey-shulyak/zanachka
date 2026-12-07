import Foundation
import Synchronization

public enum Kind: String, Sendable, Codable, Hashable {
    case expense, income, transfer, exchange, investment
}

public enum Sign: String, Sendable, Codable, Hashable {
    case incoming = "in"
    case outgoing = "out"

    public init(amountMinor: Int) { self = amountMinor < 0 ? .outgoing : .incoming }
}

public struct RuleSpec: Sendable, Equatable {
    public var id: String
    public var priority: Int
    public var matchDescRegex: String?
    public var matchMcc: [Int]?
    public var matchCounterparty: String?
    public var matchSign: Sign?
    public var matchMinAbsMinor: Int?
    public var matchMaxAbsMinor: Int?
    public var matchBank: String?
    public var accountID: String?
    public var setsKind: Kind?
    public var setsCategoryKey: String?

    public init(
        id: String, priority: Int, matchDescRegex: String? = nil, matchMcc: [Int]? = nil,
        matchCounterparty: String? = nil, matchSign: Sign? = nil, matchMinAbsMinor: Int? = nil,
        matchMaxAbsMinor: Int? = nil, matchBank: String? = nil, accountID: String? = nil,
        setsKind: Kind? = nil, setsCategoryKey: String? = nil
    ) {
        self.id = id
        self.priority = priority
        self.matchDescRegex = matchDescRegex
        self.matchMcc = matchMcc
        self.matchCounterparty = matchCounterparty
        self.matchSign = matchSign
        self.matchMinAbsMinor = matchMinAbsMinor
        self.matchMaxAbsMinor = matchMaxAbsMinor
        self.matchBank = matchBank
        self.accountID = accountID
        self.setsKind = setsKind
        self.setsCategoryKey = setsCategoryKey
    }

    /// "Always put X in Y": an exact, case-insensitive description match.
    public static func always(
        id: String, priority: Int, description: String, sign: Sign, categoryKey: String
    ) -> RuleSpec {
        RuleSpec(
            id: id, priority: priority, matchDescRegex: "^\(escapeRegex(description.trimmed))$",
            matchSign: sign, setsCategoryKey: categoryKey)
    }
}

public struct AccountInfo: Sendable, Equatable {
    public var id: String
    public var bank: String
    public var currency: String
    public var iban: String?
    public var maskedPans: [String]
    /// Set on a monobank jar: its title, as card statements quote it.
    public var jarTitle: String?

    public init(id: String, bank: String, currency: String, iban: String? = nil, maskedPans: [String] = [], jarTitle: String? = nil) {
        self.id = id
        self.bank = bank
        self.currency = currency
        self.iban = iban
        self.maskedPans = maskedPans
        self.jarTitle = jarTitle
    }
}

public protocol RuleTarget {
    var accountID: String { get }
    var description: String { get }
    var counterparty: String? { get }
    var counterIban: String? { get }
    var mcc: Int? { get }
    var amountMinor: Int { get }
}

public func escapeRegex(_ s: String) -> String {
    let special = Set(".*+?^${}()|[]\\")
    return String(s.flatMap { special.contains($0) ? ["\\", $0] : [$0] })
}

/// "444411****1111" matches the same card however many stars the source uses.
public func panPattern(_ pan: String) -> String {
    pan.split(separator: /\*+/, omittingEmptySubsequences: false).map { escapeRegex(String($0)) }.joined(separator: "\\*+")
}

/// Compiled once per pattern: classifying compares every row with every rule, and compiling dominated it.
private let compiledPatterns = Mutex<[String: Regex<AnyRegexOutput>?]>([:])

func matches(_ pattern: String, _ text: String) -> Bool {
    let regex = compiledPatterns.withLock { cache in
        if let known = cache[pattern] { return known }
        let made = try? Regex(pattern).ignoresCase()
        cache[pattern] = made
        return made
    }
    guard let regex else { return false }
    return text.contains(regex)
}

public func ruleMatches(_ rule: RuleSpec, _ t: some RuleTarget, account: AccountInfo?) -> Bool {
    let text = [t.description, t.counterparty ?? ""]
    if let re = rule.matchDescRegex, !text.contains(where: { matches(re, $0) }) { return false }
    if let mccs = rule.matchMcc, !(t.mcc.map(mccs.contains) ?? false) { return false }
    if let cp = rule.matchCounterparty {
        let re = panPattern(cp)
        if !(text + [t.counterIban ?? ""]).contains(where: { matches(re, $0) }) { return false }
    }
    if rule.matchSign == .incoming && t.amountMinor <= 0 { return false }
    if rule.matchSign == .outgoing && t.amountMinor >= 0 { return false }
    let abs = Swift.abs(t.amountMinor)
    if let min = rule.matchMinAbsMinor, abs < min { return false }
    if let max = rule.matchMaxAbsMinor, abs > max { return false }
    if let bank = rule.matchBank, account?.bank.lowercased() != bank.lowercased() { return false }
    if let id = rule.accountID, id != t.accountID { return false }
    return true
}

/// A rule that only looks at the MCC is the merchant-type map, not a user rule.
public func isMccOnly(_ rule: RuleSpec) -> Bool {
    rule.matchMcc != nil && rule.matchDescRegex == nil && rule.matchCounterparty == nil
        && rule.matchSign == nil && rule.matchMinAbsMinor == nil && rule.matchMaxAbsMinor == nil
        && rule.matchBank == nil && rule.accountID == nil
}

public func findRule(_ rules: [RuleSpec], _ t: some RuleTarget, account: AccountInfo?) -> RuleSpec? {
    rules.enumerated()
        .sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
        .first { ruleMatches($0.element, t, account: account) }?.element
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
