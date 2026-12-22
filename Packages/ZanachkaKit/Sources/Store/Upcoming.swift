import Domain
import Foundation
import SQLiteData

/// Recurring payments and installments of one month on a single timeline.
public struct UpcomingOverview: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var description: String
        public var categoryKey: String?
        /// In hryvnias; a payment added in another currency is converted at the latest NBU rate.
        public var amountMinor: Int
        /// What the user typed, in `currency`; equals `amountMinor` for hryvnias.
        public var ownMinor: Int
        public var currency: String
        public var paidMinor: Int
        public var day: Int
        public var status: Recurring.Status
        /// The merchant key; payments are grouped by it, so it is unique in a month.
        public var key: String
        /// Added by the user, not found by the app.
        public var isManual: Bool
        public var id: String { key }
    }

    public var month: MonthKey
    public var items: [Item]
    /// What is still to pay this month.
    public var remainingMinor: Int
}

extension Store {
    public func upcoming(_ month: MonthKey, today: Date = Date(), calendar: Calendar = .current) throws -> UpcomingOverview {
        let marks = try recurringMarks()
        let toUAH = { (minor: Int, currency: String) in (try? self.uahMinor(minor, currency: currency, at: today)) ?? nil }
        let items = Self.recurring(Self.outRows(try classifiedRows()), marks: marks, month: month, today: today, calendar: calendar, toUAH: toUAH).map { r in
            let mark = marks.first { $0.id == RecurringMark.id(for: Recurring.key(r.description)) && $0.amountMinor != nil }
            let foreign = mark.flatMap { m in m.currency.flatMap { $0 == "UAH" ? nil : (m.amountMinor!, $0) } }
            return UpcomingOverview.Item(
                description: r.description, categoryKey: r.categoryKey, amountMinor: r.amount, ownMinor: foreign?.0 ?? r.amount,
                currency: foreign?.1 ?? "UAH", paidMinor: r.paid, day: r.day,
                status: r.status, key: Recurring.key(r.description), isManual: mark != nil)
        }
        return UpcomingOverview(
            month: month, items: items,
            remainingMinor: items.filter { $0.status != .paid }.reduce(0) { $0 + max($1.amountMinor - $1.paidMinor, 0) })
    }

    public func recurringMarks() throws -> [RecurringMark] {
        try database.read { try RecurringMark.all.fetchAll($0) }
    }

    /// The payments the app found, with the user's marks applied: ignored ones dropped, ones added by hand included,
    /// and "paid" or "not paid" for the month taking precedence over what the bank shows.
    static func recurring(
        _ rows: [OutRow], marks: [RecurringMark], month: MonthKey, today: Date, calendar: Calendar,
        toUAH: (Int, String) -> Int? = { minor, _ in minor }
    ) -> [Recurring] {
        let byID = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mark = { (r: Recurring) in byID[RecurringMark.id(for: Recurring.key(r.description))] }
        var out = findRecurring(rows, month: month, today: today, calendar: calendar).filter { mark($0)?.isIgnored != true }
        let days = calendar.range(of: .day, in: .month, for: month.interval(in: calendar).start)?.count ?? 31
        for m in marks where !m.isIgnored {
            guard let own = m.amountMinor, let day = m.day.map({ min(max($0, 1), days) }) else { continue }
            // Without a rate yet, the typed amount stands in rather than nothing.
            let amount = m.currency.map { $0 == "UAH" ? own : toUAH(own, $0) ?? own } ?? own
            if let i = out.firstIndex(where: { mark($0)?.id == m.id }) {
                out[i].amount = amount
                out[i].day = day
            } else {
                let key = Recurring.key(m.name)
                let mine = rows.filter { Recurring.key($0.description) == key }
                let paid = mine.filter { MonthKey($0.occurredAt, calendar: calendar) == month }.reduce(0) { $0 - $1.amountMinor }
                out.append(
                    Recurring(
                        description: m.name, categoryKey: mine.last?.categoryKey, amount: amount, day: day, seen: 0, paid: paid,
                        status: .due))
            }
        }
        for i in out.indices {
            let r = out[i]
            if let m = mark(r), m.markedMonth == month.description {
                out[i].paid = m.markedPaid ? max(r.paid, r.amount) : 0
            }
            out[i].status = Recurring.status(paid: out[i].paid, amount: r.amount, day: r.day, month: month, today: today, calendar: calendar)
        }
        return out.enumerated().sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }.map(\.element)
    }

    /// The merchant's payments, newest first.
    public func recurringHistory(_ key: String, limit: Int = 6) throws -> [OutRow] {
        Array(Self.outRows(try classifiedRows()).filter { Recurring.key($0.description) == key }.sorted { $0.occurredAt > $1.occurredAt }.prefix(limit))
    }

    /// "Mark as paid" or "Not paid" for one month; nil takes the mark back so the bank decides again.
    public func markRecurring(_ name: String, paid: Bool?, in month: MonthKey, at date: Date = Date()) throws {
        try editMark(name, at: date) { m in
            m.markedMonth = paid == nil ? nil : month.description
            m.markedPaid = paid ?? false
        }
    }

    /// "Not a regular payment": it leaves Upcoming, also when it was added by hand. Returns the mark as it was, for Undo.
    @discardableResult
    public func ignoreRecurring(_ name: String, at date: Date = Date()) throws -> RecurringMark {
        var before = RecurringMark(id: "", name: name)
        try editMark(name, at: date) { m in
            before = m
            m.isIgnored = true
            m.amountMinor = nil
            m.day = nil
            m.currency = nil
        }
        return before
    }

    /// Undo of `ignoreRecurring`: puts the mark back as it was.
    public func restoreRecurring(_ before: RecurringMark, at date: Date = Date()) throws {
        try editMark(before.name, at: date) { m in
            m.isIgnored = before.isIgnored
            m.amountMinor = before.amountMinor
            m.day = before.day
            m.currency = before.currency
        }
    }

    /// A monthly payment the app didn't find; for one it found, the amount and day replace its own.
    public func addRecurring(_ name: String, amountMinor: Int, currency: String = "UAH", day: Int, at date: Date = Date()) throws {
        try editMark(name, at: date) { m in
            m.name = name
            m.isIgnored = false
            m.amountMinor = amountMinor
            m.currency = currency == "UAH" ? nil : currency
            m.day = day
        }
    }

    private func editMark(_ name: String, at date: Date, _ change: (inout RecurringMark) -> Void) throws {
        let id = RecurringMark.id(for: Recurring.key(name))
        try database.write { db in
            var m = try RecurringMark.find(id).fetchOne(db) ?? RecurringMark(id: id, name: name)
            change(&m)
            m.updatedAt = date
            try RecurringMark.upsert { m }.execute(db)
        }
    }

    static func outRows(_ rows: [Classified]) -> [OutRow] {
        rows.compactMap { r in
            r.kind == .expense && r.amountMinor < 0
                ? r.uahMinor.map { OutRow(description: r.row.description, categoryKey: r.categoryKey, amountMinor: $0, occurredAt: r.occurredAt) }
                : nil
        }
    }
}
