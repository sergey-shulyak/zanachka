import Foundation

public enum CategorySource: String, Sendable, Codable, Hashable {
    case rule, mcc, model, manual, none
}

public struct ClassTxn: RuleTarget, Sendable, Equatable {
    public var id: String
    public var accountID: String
    public var occurredAt: Date
    public var description: String
    public var counterparty: String?
    public var counterIban: String?
    public var mcc: Int?
    public var amountMinor: Int
    public var currency: String
    public var opAmountMinor: Int?
    public var opCurrency: String?
    public var kind: Kind
    public var categoryKey: String?
    public var categorySource: CategorySource
    public var needsReview: Bool
    public var ruleID: String?
    public var transferGroup: String?

    public init(
        id: String, accountID: String, occurredAt: Date, description: String, counterparty: String? = nil,
        counterIban: String? = nil, mcc: Int? = nil, amountMinor: Int, currency: String,
        opAmountMinor: Int? = nil, opCurrency: String? = nil, kind: Kind = .expense, categoryKey: String? = nil,
        categorySource: CategorySource = .none, needsReview: Bool = true, ruleID: String? = nil,
        transferGroup: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.occurredAt = occurredAt
        self.description = description
        self.counterparty = counterparty
        self.counterIban = counterIban
        self.mcc = mcc
        self.amountMinor = amountMinor
        self.currency = currency
        self.opAmountMinor = opAmountMinor
        self.opCurrency = opCurrency
        self.kind = kind
        self.categoryKey = categoryKey
        self.categorySource = categorySource
        self.needsReview = needsReview
        self.ruleID = ruleID
        self.transferGroup = transferGroup
    }

    mutating func set(kind: Kind, categoryKey: String? = nil, source: CategorySource = .none, ruleID: String? = nil, needsReview: Bool) {
        self.kind = kind
        self.categoryKey = categoryKey
        self.categorySource = source
        self.ruleID = ruleID
        self.needsReview = needsReview
    }
}

public struct ClassifyContext: Sendable {
    public var accounts: [AccountInfo]
    public var rules: [RuleSpec]
    public var categoryType: [String: Kind]

    public init(accounts: [AccountInfo], rules: [RuleSpec], categoryType: [String: Kind]) {
        self.accounts = accounts
        self.rules = rules
        self.categoryType = categoryType
    }
}

public struct ClassifyResult: Sendable {
    public var fresh: [ClassTxn]
    public var pool: [ClassTxn]
    public var changed: [ClassTxn]
    public var ruleHits: [String: Int]
}

/// Descriptions monobank uses for moves between own accounts.
nonisolated(unsafe) private let ownTransfer =
    /^(Переказ на картку|З (білої|чорної|платинової|залізної) картки|На (білу|чорну|платинову|залізну) картку|З (гривневого|валютного|доларового|євро) рахунку ФОП|На (гривневий|валютний|доларовий|євро) рахунок ФОП)$/
    .ignoresCase()

private let day: TimeInterval = 86_400
/// Both legs flagged as own transfers: the second can land in a later month.
private let flaggedWindow = 31 * day
/// One leg flagged, the other just a matching amount.
private let looseWindow = 3 * day

/// A top-up of (or withdrawal from) one of the user's own monobank jars.
public func isOwnJar(_ t: ClassTxn, _ ctx: ClassifyContext) -> Bool {
    let text = "\(t.description) \(t.counterparty ?? "")".lowercased()
    return ctx.accounts.contains { a in
        guard let title = a.jarTitle?.lowercased(), !title.isEmpty else { return false }
        return text.contains("«\(title)»") || t.description.trimmed.lowercased() == title
    }
}

public func isOwnTransfer(_ t: ClassTxn, _ ctx: ClassifyContext) -> Bool {
    if t.description.trimmed.wholeMatch(of: ownTransfer) != nil { return true }
    let text = [t.description, t.counterparty ?? ""]
    return ctx.accounts.contains { a in
        a.id != t.accountID
            && ((a.iban != nil && t.counterIban == a.iban)
                || a.maskedPans.contains { pan in text.contains { matches(panPattern(pan), $0) } })
    }
}

private func kindBySign(_ t: ClassTxn) -> Kind { t.amountMinor < 0 ? .expense : .income }

/// Money back from a merchant the same card paid within 90 days becomes negative spending in that
/// payment's category, sent to Review; the user confirms or calls it income.
public func markRefunds(_ rows: inout [ClassTxn]) {
    let key = { (t: ClassTxn) in "\(t.accountID)\n\(t.description.trimmed.lowercased())" }
    let paid = Dictionary(grouping: rows.filter { $0.kind == .expense && $0.amountMinor < 0 }, by: key)
    for i in rows.indices {
        let r = rows[i]
        guard r.kind == .income, r.amountMinor > 0, r.categorySource != .manual, r.transferGroup == nil else { continue }
        let match = paid[key(r)]?
            .filter { $0.occurredAt <= r.occurredAt && r.occurredAt.timeIntervalSince($0.occurredAt) <= 90 * day && -$0.amountMinor >= r.amountMinor }
            .max { $0.occurredAt < $1.occurredAt }
        guard let match else { continue }
        rows[i].set(kind: .expense, categoryKey: match.categoryKey, source: match.categorySource, needsReview: true)
    }
}

private func sameAmount(_ a: Int, _ b: Int) -> Bool {
    Double(abs(abs(a) - abs(b))) <= Double(abs(a)) * 0.01
}

/// Whether b is the other leg of a, and if so whether it's a currency exchange.
private func legsMatch(_ a: ClassTxn, _ b: ClassTxn) -> Kind? {
    if a.accountID == b.accountID { return nil }
    if a.amountMinor.signum() == b.amountMinor.signum() { return nil }
    if a.currency == b.currency { return sameAmount(a.amountMinor, b.amountMinor) ? .transfer : nil }
    let cross =
        (a.opCurrency == b.currency && a.opAmountMinor.map { sameAmount($0, b.amountMinor) } == true)
        || (b.opCurrency == a.currency && b.opAmountMinor.map { sameAmount($0, a.amountMinor) } == true)
    return cross ? .exchange : nil
}

/// Runs the pipeline over `fresh` rows; `pool` holds earlier rows still open for
/// transfer linking. Manual labels are never touched.
public func classify(fresh: [ClassTxn], pool: [ClassTxn], context ctx: ClassifyContext) -> ClassifyResult {
    var rows = fresh + pool
    let before = rows
    var ruleHits: [String: Int] = [:]
    let accounts = Dictionary(ctx.accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var flagged = Set<String>()
    var jarred = Set<String>()
    let open = fresh.indices.filter { rows[$0].categorySource != .manual }

    // 0. Own jars have no statement, so a jar top-up is a finished transfer on its own.
    for i in open where isOwnJar(rows[i], ctx) {
        rows[i].set(kind: .transfer, needsReview: false)
        jarred.insert(rows[i].id)
    }

    // 1. Own-transfer markers: tentative until the other leg is found.
    for i in open where !jarred.contains(rows[i].id) && isOwnTransfer(rows[i], ctx) {
        rows[i].set(kind: .transfer, needsReview: true)
        flagged.insert(rows[i].id)
    }

    // 2–3. "Always" rules, then the merchant-type map.
    for i in open where !flagged.contains(rows[i].id) && !jarred.contains(rows[i].id) {
        let t = rows[i]
        guard let rule = findRule(ctx.rules, t, account: accounts[t.accountID]) else {
            rows[i].set(kind: kindBySign(t), needsReview: true)
            continue
        }
        ruleHits[rule.id, default: 0] += 1
        let categoryType = rule.setsCategoryKey.flatMap { ctx.categoryType[$0] }
        rows[i].set(
            kind: rule.setsKind ?? categoryType ?? kindBySign(t),
            categoryKey: rule.setsCategoryKey,
            source: isMccOnly(rule) || BuiltInCategory.isMapRule(rule) ? .mcc : .rule,
            ruleID: rule.id,
            needsReview: rule.setsKind == .transfer ? false : rule.setsCategoryKey == nil)
        if rule.setsKind == .transfer { flagged.insert(t.id) }
    }
    for t in rows where t.kind == .transfer && t.transferGroup == nil && !isOwnJar(t, ctx) {
        flagged.insert(t.id)
    }

    // Link legs, across syncs and month boundaries; closest pairs first.
    var pairs: [(a: Int, b: Int, kind: Kind, gap: TimeInterval, order: Int)] = []
    for a in rows.indices where flagged.contains(rows[a].id) && rows[a].transferGroup == nil {
        for b in rows.indices where b != a && rows[b].transferGroup == nil && !isOwnJar(rows[b], ctx) {
            guard rows[b].categorySource != .manual || rows[b].kind == .transfer,
                let kind = legsMatch(rows[a], rows[b])
            else { continue }
            let gap = abs(rows[b].occurredAt.timeIntervalSince(rows[a].occurredAt))
            if gap <= (flagged.contains(rows[b].id) ? flaggedWindow : looseWindow) {
                pairs.append((a, b, kind, gap, pairs.count))
            }
        }
    }
    pairs.sort { ($0.gap, $0.order) < ($1.gap, $1.order) }
    for p in pairs where rows[p.a].transferGroup == nil && rows[p.b].transferGroup == nil {
        let ids = [rows[p.a].id, rows[p.b].id].sorted()
        let group = "tg-\(ids[0])-\(ids[1])"
        for leg in [p.a, p.b] {
            let byRule = rows[leg].categorySource == .rule && rows[leg].kind == .transfer
            let source: CategorySource = rows[leg].categorySource == .manual ? .manual : byRule ? .rule : .none
            rows[leg].set(kind: p.kind, source: source, ruleID: byRule ? rows[leg].ruleID : nil, needsReview: false)
            rows[leg].transferGroup = group
        }
    }

    return ClassifyResult(
        fresh: Array(rows[..<fresh.count]),
        pool: Array(rows[fresh.count...]),
        changed: rows.indices.filter { rows[$0] != before[$0] }.map { rows[$0] },
        ruleHits: ruleHits)
}
