import Domain
import Foundation
import SQLiteData
import Synchronization

public struct Store: Sendable {
    public let database: any DatabaseWriter
    let cache = ClassifiedCache()

    public init(database: any DatabaseWriter) throws {
        try migrate(database)
        self.database = database
    }

    public static func inMemory() throws -> Store { try Store(database: DatabaseQueue()) }

    /// Runs store work off the main actor at the pool's own QoS, so no caller waits on a lower-priority reader.
    public func perform<T: Sendable>(_ work: @escaping @Sendable (Store) throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try work(self) }.value
    }

    // MARK: Bank facts

    public func save(accounts: [Account]) throws {
        try database.write { db in
            for a in accounts { try Account.upsert { a }.execute(db) }
        }
    }

    public func save(transactions: [BankTransaction]) throws {
        try database.write { db in
            for t in transactions { try BankTransaction.upsert { t }.execute(db) }
        }
    }

    /// Rows of one account in (start, end] that the bank no longer returns, e.g. cancelled holds.
    /// Rows the user categorized or marked are held, and the user is asked; with iCloud the delete reaches every device.
    public func deleteTransactions(account accountID: String, after start: Date, through end: Date, keeping ids: Set<String>) throws {
        try database.write { db in
            let inWindow = try BankTransaction.where { $0.accountID.eq(accountID) && $0.occurredAt.gt(start) && $0.occurredAt.lte(end) }
                .fetchAll(db).map(\.id)
            let back = inWindow.filter { ids.contains($0) }
            if !back.isEmpty { try VanishedRow.where { $0.id.in(back) }.delete().execute(db) }
            let stale = inWindow.filter { !ids.contains($0) }
            guard !stale.isEmpty else { return }
            let decided = Set(try CategoryDecision.where { $0.transactionID.in(stale) }.fetchAll(db).map(\.transactionID))
                .union(try WithdrawalMark.where { $0.transactionID.in(stale) }.fetchAll(db).map(\.transactionID))
                .union(try DebtRepayment.where { $0.transactionID.in(stale.map(Optional.some)) }.fetchAll(db).compactMap(\.transactionID))
                .union(try Debt.where { $0.sourceTransactionID.in(stale.map(Optional.some)) }.fetchAll(db).compactMap(\.sourceTransactionID))
            let silent = stale.filter { !decided.contains($0) }
            if !silent.isEmpty { try BankTransaction.where { $0.id.in(silent) }.delete().execute(db) }
            for id in decided {
                try db.execute(sql: #"INSERT OR IGNORE INTO "vanishedRows" ("id", "kept") VALUES (?, 0)"#, arguments: [id])
            }
        }
    }

    public func accounts() throws -> [Account] {
        try database.read { try Account.all.fetchAll($0) }
    }

    public func transactions() throws -> [BankTransaction] {
        try database.read { try BankTransaction.order { $0.occurredAt.desc() }.fetchAll($0) }
    }

    // MARK: Decisions

    /// Records the user's category for a payment on top of what this device sees as current.
    @discardableResult
    public func setCategory(_ key: String?, kind: Kind? = nil, for transactionID: String, at date: Date = Date()) throws -> CategoryDecision {
        try database.write { db in
            let heads = Self.heads(try CategoryDecision.where { $0.transactionID.eq(transactionID) }.fetchAll(db))
            let d = CategoryDecision(
                id: UUID().uuidString, transactionID: transactionID, categoryKey: key, kind: kind?.rawValue,
                replaces: Self.replacing(heads), decidedAt: date)
            try CategoryDecision.insert { d }.execute(db)
            try AISuggestion.where { $0.transactionID.eq(transactionID) }.delete().execute(db)
            return d
        }
    }

    /// Takes back a decision just made: the one it replaced is current again, or the automatic category.
    public func undo(_ decision: CategoryDecision, at date: Date = Date()) throws {
        let replaced = decision.replaces?.split(separator: ",").map(String.init) ?? []
        let previous = try database.read { db in
            try CategoryDecision.where { $0.id.in(replaced) }.order { $0.decidedAt.desc() }.fetchOne(db)
        }
        try setCategory(previous?.categoryKey, kind: previous?.kind.flatMap(Kind.init), for: decision.transactionID, at: date)
    }

    /// Review's "Later": the payment moves behind the rest of the queue on every device.
    /// Returns when it was marked before, for undo.
    @discardableResult
    public func markLater(_ transactionID: String, at date: Date = Date()) throws -> Date? {
        let id = StableID.hash("later\n\(transactionID)")
        let mark = ReviewLater(id: id, transactionID: transactionID, markedAt: date)
        return try database.write { db in
            let previous = try ReviewLater.find(id).fetchOne(db)?.markedAt
            try ReviewLater.upsert { mark }.execute(db)
            return previous
        }
    }

    /// Takes back "Later": the earlier mark returns, or the payment is back in its place in the queue.
    public func unmarkLater(_ transactionID: String, restoring previous: Date?) throws {
        let id = StableID.hash("later\n\(transactionID)")
        try database.write { db in
            if let previous {
                try ReviewLater.upsert { ReviewLater(id: id, transactionID: transactionID, markedAt: previous) }.execute(db)
            } else {
                try ReviewLater.find(id).delete().execute(db)
            }
        }
    }

    public func category(for transactionID: String) throws -> CategoryDecision? {
        try database.read { db in
            Self.current(try CategoryDecision.where { $0.transactionID.eq(transactionID) }.fetchAll(db))
        }
    }

    /// Decisions made on top of the same one, unresolved since: each list is shown to the user to pick from.
    public func categoryConflicts() throws -> [[CategoryDecision]] {
        try Self.conflicts(database.read { try CategoryDecision.all.fetchAll($0) }, by: \.transactionID)
    }

    /// Marks a bank row as a withdrawal into a holding; nil removes the mark.
    @discardableResult
    /// `amountMinor` is what the holding received, typed by the user for coins; nil converts at the NBU rate of the day.
    public func markWithdrawal(
        _ transactionID: String, into holdingID: String?, amountMinor: Int? = nil, at date: Date = Date()
    ) throws -> WithdrawalMark {
        try mark(transactionID, holdingID: holdingID, investmentID: nil, amountMinor: amountMinor, at: date)
    }

    /// Marks a bank row as money put into an investment; it counts as a transfer and the investment grows by it.
    @discardableResult
    public func markInvestment(
        _ transactionID: String, into investmentID: String, amountMinor: Int? = nil, at date: Date = Date()
    ) throws -> WithdrawalMark {
        try mark(transactionID, holdingID: nil, investmentID: investmentID, amountMinor: amountMinor, at: date)
    }

    private func mark(
        _ transactionID: String, holdingID: String?, investmentID: String?, amountMinor: Int?, at date: Date
    ) throws -> WithdrawalMark {
        try database.write { db in
            let heads = Self.heads(try WithdrawalMark.where { $0.transactionID.eq(transactionID) }.fetchAll(db))
            let m = WithdrawalMark(
                id: UUID().uuidString, transactionID: transactionID, holdingID: holdingID, investmentID: investmentID, amountMinor: amountMinor,
                replaces: Self.replacing(heads), decidedAt: date)
            try WithdrawalMark.insert { m }.execute(db)
            try AISuggestion.where { $0.transactionID.eq(transactionID) }.delete().execute(db)
            return m
        }
    }

    /// The withdrawal mark in effect for a bank row, if any.
    public func withdrawalMark(for transactionID: String) throws -> WithdrawalMark? {
        try database.read { db in Self.current(try WithdrawalMark.where { $0.transactionID.eq(transactionID) }.fetchAll(db)) }
    }

    public func withdrawalConflicts() throws -> [[WithdrawalMark]] {
        try Self.conflicts(database.read { try WithdrawalMark.all.fetchAll($0) }, by: \.transactionID)
    }

    /// "Always put X in Y". The id comes from the merchant and sign, so a second rule for the same merchant replaces the first on every device.
    @discardableResult
    public func addRule(merchant: String, sign: Sign, categoryKey: String, at date: Date = Date()) throws -> CategoryRule {
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = Self.ruleID(merchant: name, sign: sign)
        let rule = CategoryRule(id: id, merchant: name, sign: sign.rawValue, categoryKey: categoryKey, createdAt: date)
        try database.write { db in
            try CategoryRule.find(id).delete().execute(db)
            try CategoryRule.insert { rule }.execute(db)
        }
        return rule
    }

    public func rules() throws -> [CategoryRule] {
        try database.read { try CategoryRule.all.fetchAll($0) }
    }

    /// The rule for this merchant and direction, if any.
    public func rule(merchant: String, sign: Sign) throws -> CategoryRule? {
        let id = Self.ruleID(merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines), sign: sign)
        return try database.read { try CategoryRule.find(id).fetchOne($0) }
    }

    public func deleteRule(_ id: String) throws {
        try database.write { db in try CategoryRule.find(id).delete().execute(db) }
    }

    private static func ruleID(merchant: String, sign: Sign) -> String {
        StableID.hash("rule\n\(merchant.lowercased())\n\(sign.rawValue)")
    }

    // MARK: Holdings and manual entries

    @discardableResult
    public func addHolding(name: String, currency: String, amountMinor: Int, kind: String = "cash", creditLimitMinor: Int = 0, at date: Date = Date()) throws -> Holding {
        let h = Holding(id: UUID().uuidString, name: name, currency: currency, createdAt: date, kind: kind, creditLimitMinor: creditLimitMinor)
        try database.write { db in
            try Holding.insert { h }.execute(db)
            try HoldingValue.insert { HoldingValue(id: UUID().uuidString, holdingID: h.id, amountMinor: amountMinor, recordedAt: date) }.execute(db)
        }
        return h
    }

    /// A newly typed value; it is carried forward until the next one.
    public func recordValue(of holdingID: String, amountMinor: Int, at date: Date = Date()) throws {
        try database.write { db in
            try HoldingValue.insert { HoldingValue(id: UUID().uuidString, holdingID: holdingID, amountMinor: amountMinor, recordedAt: date) }.execute(db)
        }
    }

    @discardableResult
    public func addManualEntry(
        from holdingID: String, description: String, amountMinor: Int, categoryKey: String?, kind: String = "expense",
        to toHoldingID: String? = nil, at date: Date = Date(), createdAt: Date = Date()
    ) throws -> ManualEntry {
        let e = ManualEntry(
            id: UUID().uuidString, holdingID: holdingID, occurredAt: date, description: description, amountMinor: amountMinor,
            categoryKey: categoryKey, kind: kind, toHoldingID: toHoldingID, createdAt: createdAt)
        try database.write { db in try ManualEntry.insert { e }.execute(db) }
        return e
    }

    /// Edits an entry typed by hand; the holding it came from may change too. It keeps the time it was first typed.
    public func updateManualEntry(
        _ id: String, from holdingID: String, description: String, amountMinor: Int, categoryKey: String?, kind: String = "expense",
        to toHoldingID: String? = nil, at date: Date
    ) throws {
        try database.write { db in
            let created = try ManualEntry.find(id).fetchOne(db)?.createdAt
            let e = ManualEntry(
                id: id, holdingID: holdingID, occurredAt: date, description: description, amountMinor: amountMinor,
                categoryKey: categoryKey, kind: kind, toHoldingID: toHoldingID, createdAt: created)
            try ManualEntry.upsert { e }.execute(db)
        }
    }

    /// The latest purchase typed by hand; the next one starts from its holding and category.
    public func lastManualEntry() throws -> ManualEntry? {
        try database.read { try ManualEntry.order { $0.occurredAt.desc() }.limit(1).fetchOne($0) }
    }

    /// The latest typed entry of one kind, for its default category.
    public func lastManualEntry(kind: String) throws -> ManualEntry? {
        try database.read { try ManualEntry.where { $0.kind.eq(kind) }.order { $0.occurredAt.desc() }.limit(1).fetchOne($0) }
    }

    /// The amount goes back to the holding.
    public func deleteManualEntry(_ id: String) throws {
        try database.write { db in try ManualEntry.where { $0.id.eq(id) }.delete().execute(db) }
    }

    public func balance(of holdingID: String, at date: Date = Date()) throws -> Int {
        try database.read { try Self.balance(of: holdingID, at: date, in: $0) }
    }

    static func balance(of holdingID: String, at date: Date, in db: Database) throws -> Int {
        do {
            guard let holding = try Holding.find(holdingID).fetchOne(db) else { return 0 }
            let snapshots = try HoldingValue.where { $0.holdingID.eq(holdingID) }.fetchAll(db)
                .map { HoldingSnapshot(recordedAt: $0.recordedAt, amountMinor: $0.amountMinor) }
            let typed = try ManualEntry.all.fetchAll(db).compactMap { e -> HoldingMovement? in
                let sign: Int
                switch (e.holdingID == holdingID, e.toHoldingID == holdingID && e.kind == "transfer", e.kind) {
                case (true, _, "income"): sign = 1
                case (true, _, _): sign = -1
                case (_, true, _): sign = 1
                default: return nil
                }
                return HoldingMovement(occurredAt: e.occurredAt, amountMinor: sign * e.amountMinor, recordedAt: e.createdAt)
            }
            let added = try Self.markedMovements(currency: holding.currency, in: db) { $0.holdingID == holdingID }
            return holdingBalance(snapshots: snapshots, movements: typed + added, at: date)
        }
    }

    /// What the bank rows with a current mark matching `isTarget` add, in `currency`.
    /// With `countsFromMark`, an older payment marked after a typed value still adds to it.
    static func markedMovements(currency: String, countsFromMark: Bool = false, in db: Database, where isTarget: (WithdrawalMark) -> Bool) throws -> [HoldingMovement] {
        try markedPayments(currency: currency, in: db, where: isTarget).compactMap { p in
            p.amountMinor.map {
                HoldingMovement(occurredAt: p.transaction.occurredAt, amountMinor: $0, recordedAt: countsFromMark ? p.mark.decidedAt : nil)
            }
        }
    }

    /// The bank rows with a current mark matching `isTarget`; the amount is nil without a rate into `currency`.
    static func markedPayments(
        currency: String, in db: Database, where isTarget: (WithdrawalMark) -> Bool
    ) throws -> [(transaction: BankTransaction, mark: WithdrawalMark, amountMinor: Int?)] {
        let marks = Dictionary(
            Dictionary(grouping: try WithdrawalMark.all.fetchAll(db), by: \.transactionID)
                .compactMap { Self.current($0.value) }
                .filter(isTarget)
                .map { ($0.transactionID, $0) },
            uniquingKeysWith: { a, _ in a })
        return try BankTransaction.where { $0.id.in(Array(marks.keys)) }.fetchAll(db).compactMap { t in
            marks[t.id].map { (t, $0, $0.amountMinor ?? Self.estimate(t, into: currency, in: db)) }
        }
    }

    /// What a withdrawal adds to a holding in `currency`, before the user corrects it; nil without a rate.
    public func withdrawalEstimate(_ transactionID: String, into currency: String) throws -> Int? {
        try database.read { db in
            guard let t = try BankTransaction.find(transactionID).fetchOne(db) else { return nil }
            return Self.estimate(t, into: currency, in: db)
        }
    }

    /// Neither leg in the holding's currency: converted at the NBU rate of the day (a coin at its latest price).
    static func estimate(_ t: BankTransaction, into currency: String, in db: Database) -> Int? {
        withdrawalAmount(
            amountMinor: t.amountMinor, currency: t.currency, opAmountMinor: t.opAmountMinor, opCurrency: t.opCurrency, into: currency
        ) ?? FX.convert(abs(t.amountMinor), from: t.currency, to: currency) { c in
            (try? Self.rate(c, on: FX.nbuDate(t.occurredAt), in: db)) ?? nil
        }
    }

    // MARK: Sync cursors (local only)

    public func cursor(for accountID: String) throws -> SyncCursor {
        try database.read { try SyncCursor.find(accountID).fetchOne($0) } ?? SyncCursor(id: accountID)
    }

    public func cursors() throws -> [SyncCursor] {
        try database.read { try SyncCursor.all.fetchAll($0) }
    }

    /// When any account last reached the bank.
    public func lastSynced() throws -> Date? {
        try cursors().compactMap(\.newest).max()
    }

    public func save(cursor: SyncCursor) throws {
        try database.write { db in try SyncCursor.upsert { cursor }.execute(db) }
    }

    // MARK: Helpers

    /// Decisions no other one replaces; more than one means devices decided offline on top of each other.
    package static func heads<D: Decision>(_ rows: [D]) -> [D] {
        let replaced = Set(rows.flatMap { ($0.replaces ?? "").split(separator: ",").map(String.init) })
        return rows.filter { !replaced.contains($0.id) }
    }

    /// The decision in effect: the newest head.
    package static func current<D: Decision>(_ rows: [D]) -> D? {
        heads(rows).max { ($0.decidedAt, $0.id) < ($1.decidedAt, $1.id) }
    }

    package static func replacing<D: Decision>(_ heads: [D]) -> String? {
        heads.isEmpty ? nil : heads.map(\.id).sorted().joined(separator: ",")
    }

    static func conflicts<D: Decision>(_ rows: [D], by txn: KeyPath<D, String>) -> [[D]] {
        Dictionary(grouping: rows, by: { $0[keyPath: txn] }).values.compactMap { rows in
            let heads = heads(rows)
            return heads.count > 1 ? heads.sorted { $0.decidedAt < $1.decidedAt } : nil
        }
    }
}

package protocol Decision: Identifiable<String> {
    var decidedAt: Date { get }
    var replaces: String? { get }
}
extension CategoryDecision: Decision {}
extension WithdrawalMark: Decision {}

/// Classified rows of the last computed database state; see `changeCounter` in the schema.
final class ClassifiedCache: Sendable {
    let state = Mutex<(version: Int, rows: [Store.Classified])?>(nil)
}
