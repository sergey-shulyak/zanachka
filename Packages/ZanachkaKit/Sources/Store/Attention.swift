import Domain
import Foundation
import GRDB
import SQLiteData

/// A payment the bank no longer returns that the user had decided on.
public struct VanishedPayment: Identifiable, Sendable, Equatable {
    public let id: String
    public let description: String
    public let occurredAt: Date
    public let amountMinor: Int
    public let currency: String
    public let categoryKey: String?
    /// Set when the user marked it as a withdrawal into a holding.
    public let holdingName: String?
}

/// Two or more decisions made offline on different devices on top of the same one.
public struct DecisionConflict: Identifiable, Sendable, Equatable {
    public enum Choice: Sendable, Equatable {
        case category(key: String?, kind: String?)
        case withdrawal(holdingID: String?, investmentID: String?, holdingName: String?, amountMinor: Int?)
    }

    public struct Option: Identifiable, Sendable, Equatable {
        public let id: String
        public let choice: Choice
        public let decidedAt: Date
    }

    public var id: String { options.map(\.id).joined(separator: ",") }
    public let transactionID: String
    public let description: String
    public let occurredAt: Date
    public let amountMinor: Int
    public let currency: String
    public let options: [Option]
}

extension Store {
    /// Emits after every change that can alter classified rows, local or from iCloud.
    public func changes() -> AsyncValueObservation<Int> {
        ValueObservation.tracking { try Int.fetchOne($0, sql: #"SELECT "value" FROM "changeCounter""#) ?? 0 }.values(in: database)
    }

    public func vanishedPayments() throws -> [VanishedPayment] {
        try database.read { db in
            let ids = try VanishedRow.where { !$0.kept }.fetchAll(db).map(\.id)
            let rows = try BankTransaction.where { $0.id.in(ids) }.order { $0.occurredAt.desc() }.fetchAll(db)
            let holdings = try Self.holdingAndInvestmentNames(db)
            return try rows.map { t in
                let category = Self.current(try CategoryDecision.where { $0.transactionID.eq(t.id) }.fetchAll(db))
                let mark = Self.current(try WithdrawalMark.where { $0.transactionID.eq(t.id) }.fetchAll(db))
                return VanishedPayment(
                    id: t.id, description: t.description, occurredAt: t.occurredAt, amountMinor: t.amountMinor, currency: t.currency,
                    categoryKey: category?.categoryKey, holdingName: (mark?.holdingID ?? mark?.investmentID).flatMap { holdings[$0] })
            }
        }
    }

    /// Deletes the row with the user's decisions on it; with iCloud on, on every device.
    public func removeVanished(_ id: String) throws {
        try database.write { db in
            try CategoryDecision.where { $0.transactionID.eq(id) }.delete().execute(db)
            try WithdrawalMark.where { $0.transactionID.eq(id) }.delete().execute(db)
            try DebtRepayment.where { $0.transactionID.eq(id) }.delete().execute(db)
            try BankTransaction.where { $0.id.eq(id) }.delete().execute(db)
            try VanishedRow.where { $0.id.eq(id) }.delete().execute(db)
        }
    }

    public func keepVanished(_ id: String) throws {
        try database.write { db in try VanishedRow.where { $0.id.eq(id) }.update { $0.kept = true }.execute(db) }
    }

    public func decisionConflicts() throws -> [DecisionConflict] {
        let categories = try categoryConflicts()
        let marks = try withdrawalConflicts()
        return try database.read { db in
            let holdings = try Self.holdingAndInvestmentNames(db)
            let groups: [(String, [DecisionConflict.Option])] =
                categories.map { heads in
                    (heads[0].transactionID, heads.map { .init(id: $0.id, choice: .category(key: $0.categoryKey, kind: $0.kind), decidedAt: $0.decidedAt) })
                }
                + marks.map { heads in
                    (heads[0].transactionID, heads.map {
                        .init(id: $0.id, choice: .withdrawal(holdingID: $0.holdingID, investmentID: $0.investmentID, holdingName: ($0.holdingID ?? $0.investmentID).flatMap { holdings[$0] }, amountMinor: $0.amountMinor), decidedAt: $0.decidedAt)
                    })
                }
            return try groups.compactMap { txn, options in
                guard let t = try BankTransaction.find(txn).fetchOne(db) else { return nil }
                return DecisionConflict(
                    transactionID: t.id, description: t.description, occurredAt: t.occurredAt, amountMinor: t.amountMinor, currency: t.currency,
                    options: options)
            }
            .sorted { $0.occurredAt > $1.occurredAt }
        }
    }

    /// A new decision on top of all the conflicting ones, so every device ends with the same answer.
    public func resolve(_ conflict: DecisionConflict, with option: DecisionConflict.Option, at date: Date = Date()) throws {
        switch option.choice {
        case .category(let key, let kind):
            try setCategory(key, kind: kind.flatMap(Kind.init(rawValue:)), for: conflict.transactionID, at: date)
        case .withdrawal(let holdingID, let investmentID, _, let amountMinor):
            if let investmentID {
                try markInvestment(conflict.transactionID, into: investmentID, amountMinor: amountMinor, at: date)
            } else {
                try markWithdrawal(conflict.transactionID, into: holdingID, amountMinor: amountMinor, at: date)
            }
        }
    }

    static func holdingAndInvestmentNames(_ db: Database) throws -> [String: String] {
        Dictionary(
            try Holding.all.fetchAll(db).map { ($0.id, $0.name) } + Investment.all.fetchAll(db).map { ($0.id, $0.name) },
            uniquingKeysWith: { a, _ in a })
    }
}
