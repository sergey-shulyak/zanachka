import Foundation

public struct OutRow: Sendable {
    public var description: String
    public var categoryKey: String?
    public var amountMinor: Int
    public var occurredAt: Date

    public init(description: String, categoryKey: String?, amountMinor: Int, occurredAt: Date) {
        self.description = description
        self.categoryKey = categoryKey
        self.amountMinor = amountMinor
        self.occurredAt = occurredAt
    }
}

public struct Recurring: Sendable, Equatable {
    public enum Status: String, Sendable { case paid, due, late }
    public var description: String
    public var categoryKey: String?
    public var amount: Int
    public var day: Int
    public var seen: Int
    public var paid: Int
    public var status: Status

    public init(description: String, categoryKey: String?, amount: Int, day: Int, seen: Int, paid: Int, status: Status) {
        self.description = description
        self.categoryKey = categoryKey
        self.amount = amount
        self.day = day
        self.seen = seen
        self.paid = paid
        self.status = status
    }

    /// What groups a merchant's payments: the description, trimmed and lowercased.
    public static func key(_ description: String) -> String { description.trimmed.lowercased() }

    /// Paid once 75% has gone out this month; late two days after its day, or once the month is over.
    public static func status(paid: Int, amount: Int, day: Int, month: MonthKey, today: Date, calendar: Calendar) -> Status {
        let late = MonthKey(today, calendar: calendar) != month || calendar.component(.day, from: today) > day + 2
        return Double(paid) >= Double(amount) * 0.75 ? .paid : late ? .late : .due
    }
}

func median(_ xs: [Int]) -> Int {
    let s = xs.sorted()
    let mid = s.count / 2
    return s.count % 2 == 1 ? s[mid] : roundHalfUp(Double(s[mid - 1] + s[mid]) / 2)
}

/// Payments that come back every month: the same description in at least two of
/// the last three full months, at most twice a month (so groceries don't count),
/// with amounts within 25% of their median. `month` is the month being checked.
public func findRecurring(_ rows: [OutRow], month: MonthKey, today: Date, calendar: Calendar) -> [Recurring] {
    let window = Set([1, 2, 3].map { month.shifted(-$0) })
    let monthOf = { (d: Date) in MonthKey(d, calendar: calendar) }
    let dayOf = { (d: Date) in calendar.component(.day, from: d) }
    var order: [String] = []
    var groups: [String: [OutRow]] = [:]
    for r in rows {
        let key = Recurring.key(r.description)
        if key.isEmpty { continue }
        if groups[key] == nil { order.append(key) }
        groups[key, default: []].append(r)
    }
    var out: [Recurring] = []
    for key in order {
        let rs = groups[key]!
        let past = rs.filter { window.contains(monthOf($0.occurredAt)) }
        let perMonth = Dictionary(grouping: past) { monthOf($0.occurredAt) }
        if perMonth.count < 2 || perMonth.values.contains(where: { $0.count > 2 }) { continue }
        let amounts = past.map { -$0.amountMinor }
        let amount = median(amounts)
        if amounts.contains(where: { Double(abs($0 - amount)) > Double(amount) * 0.25 }) { continue }
        let day = median(past.map { dayOf($0.occurredAt) })
        let paid = rs.filter { monthOf($0.occurredAt) == month }.reduce(0) { $0 - $1.amountMinor }
        out.append(
            Recurring(
                description: rs[0].description.trimmed, categoryKey: rs[rs.count - 1].categoryKey,
                amount: amount, day: day, seen: perMonth.count, paid: paid,
                status: Recurring.status(paid: paid, amount: amount, day: day, month: month, today: today, calendar: calendar)))
    }
    return out.enumerated().sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }.map(\.element)
}
