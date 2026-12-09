import Domain
import Foundation
import SQLiteData

/// Upcoming's Debts section: "I owe" and "Owed to me", with their own net line. Not part of "Your zanachka".
public struct DebtsOverview: Sendable, Equatable {
    public struct Repayment: Sendable, Equatable, Identifiable {
        public var id: String
        public var amountMinor: Int
        public var paidAt: Date
        /// A bank row marked as the repayment, not typed by hand.
        public var fromBank: Bool
    }

    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String
        public var direction: DebtDirection
        public var name: String
        public var amountMinor: Int
        public var currency: String
        public var repaidMinor: Int
        public var dueDay: String?
        /// Start of the due day in the user's calendar.
        public var dueDate: Date?
        public var createdAt: Date
        public var isOverdue: Bool
        /// Marked paid, or repaid in full.
        public var isPaid: Bool
        public var markedPaid: Bool
        /// Newest first.
        public var repayments: [Repayment]
        public var remainingMinor: Int { max(amountMinor - repaidMinor, 0) }
    }

    /// Open debts, earliest due first, undated ones last.
    public var iOwe: [Item]
    public var owedToMe: [Item]
    /// Newest first.
    public var paid: [Item]
    /// Owed to you minus you owe, in hryvnias at the NBU rate of today; debts without a rate are left out.
    public var netMinor: Int
    public var hasUncounted: Bool

    public var open: [Item] { iOwe + owedToMe }
}

/// A due date as yyyy-MM-dd, so it is the same day on every device and in every time zone.
public enum DueDay {
    public static func string(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

public enum DebtError: Error, Equatable {
    case notFound
    /// The bank row is in another currency and no NBU rate is stored for its day; the user types the amount.
    case noRate
}

extension Store {
    @discardableResult
    public func addDebt(
        _ direction: DebtDirection, name: String, amountMinor: Int, currency: String, dueDay: String?, at date: Date = Date(),
        sourceTransactionID: String? = nil
    ) throws -> Debt {
        let debt = Debt(
            id: StableID.hash("debt\n\(UUID().uuidString)"), direction: direction.rawValue, name: name, amountMinor: amountMinor,
            currency: currency, dueDay: dueDay, createdAt: date, sourceTransactionID: sourceTransactionID)
        try database.write { db in
            try Debt.insert { debt }.execute(db)
            if let sourceTransactionID {
                try AISuggestion.where { $0.transactionID.eq(sourceTransactionID) }.delete().execute(db)
            }
        }
        return debt
    }

    public func updateDebt(
        _ id: String, direction: DebtDirection, name: String, amountMinor: Int, currency: String, dueDay: String?
    ) throws {
        try database.write { db in
            guard var debt = try Debt.find(id).fetchOne(db) else { throw DebtError.notFound }
            debt.direction = direction.rawValue
            debt.name = name
            debt.amountMinor = amountMinor
            debt.currency = currency
            debt.dueDay = dueDay
            try Debt.upsert { debt }.execute(db)
        }
    }

    /// Its repayments go with it; bank rows marked as them count as spending or income again.
    public func deleteDebt(_ id: String) throws {
        try database.write { db in
            try DebtRepayment.where { $0.debtID.eq(id) }.delete().execute(db)
            try Debt.find(id).delete().execute(db)
        }
    }

    /// "Paid" closes the debt whatever is left; false opens it again.
    public func setPaid(_ id: String, _ paid: Bool, at date: Date = Date()) throws {
        try database.write { db in
            guard var debt = try Debt.find(id).fetchOne(db) else { throw DebtError.notFound }
            debt.paidAt = paid ? date : nil
            try Debt.upsert { debt }.execute(db)
        }
    }

    /// A part paid back outside the bank, e.g. in cash; in the debt's currency.
    @discardableResult
    public func addRepayment(to debtID: String, amountMinor: Int, at date: Date = Date()) throws -> DebtRepayment {
        let r = DebtRepayment(id: StableID.hash("repayment\n\(UUID().uuidString)"), debtID: debtID, amountMinor: amountMinor, paidAt: date)
        try database.write { db in try DebtRepayment.insert { r }.execute(db) }
        return r
    }

    /// Removing a bank row's repayment makes it spending or income again.
    public func deleteRepayment(_ id: String) throws {
        try database.write { db in try DebtRepayment.find(id).delete().execute(db) }
    }

    /// nil is "Not a loan": the debt stays, the bank row counts as spending or income again.
    public func setLoanSource(_ debtID: String, to transactionID: String?) throws {
        try database.write { db in
            guard var debt = try Debt.find(debtID).fetchOne(db) else { throw DebtError.notFound }
            debt.sourceTransactionID = transactionID
            try Debt.upsert { debt }.execute(db)
        }
    }

    /// The debt a bank row was lent or borrowed as, if any.
    public func loan(for transactionID: String) throws -> Debt? {
        try database.read { db in try Debt.where { $0.sourceTransactionID.eq(transactionID) }.fetchOne(db) }
    }

    /// The repayment a bank row is marked as, if any.
    public func repayment(for transactionID: String) throws -> DebtRepayment? {
        try database.read { db in try DebtRepayment.find(StableID.hash("repayment\n\(transactionID)")).fetchOne(db) }
    }

    /// Marks a bank row as repaying a debt; nil removes the mark. `amountMinor` is in the debt's currency;
    /// nil takes the row's own leg in that currency, or converts at the NBU rate of the row's day.
    public func markRepayment(_ transactionID: String, debtID: String?, amountMinor: Int? = nil) throws {
        let id = StableID.hash("repayment\n\(transactionID)")
        try database.write { db in
            guard let debtID else { return try DebtRepayment.find(id).delete().execute(db) }
            guard let t = try BankTransaction.find(transactionID).fetchOne(db), let debt = try Debt.find(debtID).fetchOne(db)
            else { throw DebtError.notFound }
            guard let amount = amountMinor ?? Self.estimate(t, into: debt.currency, in: db) else { throw DebtError.noRate }
            let r = DebtRepayment(id: id, debtID: debtID, amountMinor: amount, paidAt: t.occurredAt, transactionID: transactionID)
            try DebtRepayment.upsert { r }.execute(db)
            try AISuggestion.where { $0.transactionID.eq(transactionID) }.delete().execute(db)
        }
    }

    public func debts(today: Date = Date(), calendar: Calendar = .current) throws -> DebtsOverview {
        let (debts, repayments) = try database.read { db in
            (try Debt.all.fetchAll(db), try DebtRepayment.order { $0.paidAt.desc() }.fetchAll(db))
        }
        let byDebt = Dictionary(grouping: repayments, by: \.debtID)
        let start = calendar.startOfDay(for: today)
        let items = debts.map { d in
            let paid = byDebt[d.id] ?? []
            let repaid = paid.reduce(0) { $0 + $1.amountMinor }
            let due = d.dueDay.flatMap { DueDay.date($0, calendar: calendar) }
            let isPaid = d.paidAt != nil || repaid >= d.amountMinor
            return DebtsOverview.Item(
                id: d.id, direction: DebtDirection(rawValue: d.direction) ?? .iOwe, name: d.name, amountMinor: d.amountMinor,
                currency: d.currency, repaidMinor: repaid, dueDay: d.dueDay, dueDate: due, createdAt: d.createdAt,
                isOverdue: !isPaid && due.map { $0 < start } == true, isPaid: isPaid, markedPaid: d.paidAt != nil,
                repayments: paid.map { .init(id: $0.id, amountMinor: $0.amountMinor, paidAt: $0.paidAt, fromBank: $0.transactionID != nil) })
        }
        let open = items.filter { !$0.isPaid }.sorted {
            ($0.dueDate ?? .distantFuture, $0.createdAt, $0.id) < ($1.dueDate ?? .distantFuture, $1.createdAt, $1.id)
        }
        var net = 0
        var uncounted = false
        for item in open {
            guard let uah = try uahMinor(item.remainingMinor, currency: item.currency, at: today) else {
                uncounted = true
                continue
            }
            net += item.direction == .owedToMe ? uah : -uah
        }
        return DebtsOverview(
            iOwe: open.filter { $0.direction == .iOwe }, owedToMe: open.filter { $0.direction == .owedToMe },
            paid: items.filter(\.isPaid).sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) },
            netMinor: net, hasUncounted: uncounted)
    }
}
