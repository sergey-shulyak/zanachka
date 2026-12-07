import Foundation

/// One expense or income row for the recap signals, in hryvnia minor units, amounts positive.
public struct RecapPayment: Sendable, Equatable {
    public var description: String
    public var categoryKey: String?
    public var minor: Int
    public var occurredAt: Date

    public init(description: String, categoryKey: String?, minor: Int, occurredAt: Date) {
        self.description = description
        self.categoryKey = categoryKey
        self.minor = minor
        self.occurredAt = occurredAt
    }
}

/// This month's biggest payment against its category's usual single payment (the median of `history`, the complete
/// earlier months): 3 times it or more, 2,000 ₴ or more, and only for categories with 5 earlier payments or more.
public func bigPurchase(_ payments: [RecapPayment], history: [RecapPayment]) -> RecapItem? {
    let usual = Dictionary(grouping: history) { $0.categoryKey ?? "other" }
        .filter { $0.value.count >= 5 }
        .mapValues { median($0.map(\.minor)) }
    let big = payments
        .compactMap { p -> (key: String, minor: Int, usual: Int)? in
            let key = p.categoryKey ?? "other"
            guard let u = usual[key], u > 0, p.minor >= u * 3, p.minor >= 200_000 else { return nil }
            return (key, p.minor, u)
        }
        .max { ($0.minor - $0.usual, $1.key) < ($1.minor - $1.usual, $0.key) }
    return big.map { .init(id: "purchase", kind: .bigPurchase(key: $0.key, minor: $0.minor, usualMinor: $0.usual)) }
}

/// A regular payment whose last amount this month differs from its last one before by 10% and 20 ₴ or more (so
/// exchange-rate drift in a foreign-currency subscription doesn't count); else one that became regular this month:
/// first paid last month, again this month, with the two months before on record. `regulars` are this month's, with the
/// user's marks applied; `ignored` are merchant keys the user said are not regular. Uses `Recurring.key` to group.
public func regularPayment(
    _ rows: [OutRow], regulars: [Recurring], ignored: Set<String> = [], month: MonthKey, today: Date, calendar: Calendar
) -> RecapItem? {
    let monthOf = { (d: Date) in MonthKey(d, calendar: calendar) }
    let byKey = Dictionary(grouping: rows) { Recurring.key($0.description) }
    let changed = regulars.compactMap { r -> (r: Recurring, now: Int, before: Int)? in
        let mine = (byKey[Recurring.key(r.description)] ?? []).sorted { $0.occurredAt < $1.occurredAt }
        guard let now = mine.last(where: { monthOf($0.occurredAt) == month }),
            let before = mine.last(where: { monthOf($0.occurredAt) < month })
        else { return nil }
        let (a, b) = (-now.amountMinor, -before.amountMinor)
        guard b > 0, abs(a - b) * 10 >= b, abs(a - b) >= 2_000 else { return nil }
        return (r, a, b)
    }
    if let c = changed.max(by: { abs($0.now - $0.before) < abs($1.now - $1.before) }) {
        return .init(
            id: "regular", kind: .regularChanged(name: c.r.description, key: c.r.categoryKey, minor: c.now, previousMinor: c.before))
    }
    guard let oldest = rows.map({ monthOf($0.occurredAt) }).min(), oldest <= month.shifted(-3) else { return nil }
    let started = findRecurring(rows, month: month.shifted(1), today: today, calendar: calendar).filter { r in
        let key = Recurring.key(r.description)
        let months = Set((byKey[key] ?? []).map { monthOf($0.occurredAt) })
        return !ignored.contains(key) && months.min() == month.shifted(-1) && months.contains(month)
    }
    guard let r = started.max(by: { $0.amount < $1.amount }) else { return nil }
    return .init(id: "regular", kind: .newRegular(name: r.description, key: r.categoryKey, minor: r.amount))
}

/// The merchant visited most this month, at 4 visits or more and more often than any other.
public func mostVisited(_ payments: [RecapPayment]) -> RecapItem? {
    let ranked = Dictionary(grouping: payments) { Recurring.key($0.description) }
        .filter { !$0.key.isEmpty }
        .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
    guard let top = ranked.first, top.value.count >= 4, ranked.count < 2 || ranked[1].value.count < top.value.count else { return nil }
    let latest = top.value.max { $0.occurredAt < $1.occurredAt }!
    return .init(
        id: "visits",
        kind: .visits(
            name: latest.description.trimmed, key: latest.categoryKey, count: top.value.count, minor: top.value.reduce(0) { $0 + $1.minor }))
}

/// The main regular income (in 2 of the 3 months before, at most twice a month, 1,000 ₴ or more; the largest such)
/// landing 3 days or more from its usual day (the median of its first day each month). While the month is in progress
/// and it hasn't come, `pending` once 3 days late; once the month is over and it never came, nothing.
public func incomeTiming(_ income: [RecapPayment], month: MonthKey, today: Date, calendar: Calendar) -> RecapItem? {
    let monthOf = { (d: Date) in MonthKey(d, calendar: calendar) }
    let dayOf = { (d: Date) in calendar.component(.day, from: d) }
    let window = Set([1, 2, 3].map { month.shifted(-$0) })
    let sources = Dictionary(grouping: income) { Recurring.key($0.description) }.compactMap { _, rows -> (usualDay: Int, amount: Int, rows: [RecapPayment])? in
        let perMonth = Dictionary(grouping: rows.filter { window.contains(monthOf($0.occurredAt)) }) { monthOf($0.occurredAt) }
        guard perMonth.count >= 2, !perMonth.values.contains(where: { $0.count > 2 }) else { return nil }
        let amount = median(perMonth.values.flatMap { $0.map(\.minor) })
        guard amount >= 100_000 else { return nil }
        return (median(perMonth.values.map { $0.map { dayOf($0.occurredAt) }.min()! }), amount, rows)
    }
    guard let main = sources.max(by: { $0.amount < $1.amount }) else { return nil }
    let length = calendar.range(of: .day, in: .month, for: month.interval(in: calendar).start)?.count ?? 31
    let usualDay = min(main.usualDay, length)
    if let came = main.rows.filter({ monthOf($0.occurredAt) == month }).map({ dayOf($0.occurredAt) }).min() {
        let days = came - usualDay
        return abs(days) >= 3 ? .init(id: "income", kind: .incomeTiming(days: days, pending: false)) : nil
    }
    guard monthOf(today) == month else { return nil }
    let late = dayOf(today) - usualDay
    return late >= 3 ? .init(id: "income", kind: .incomeTiming(days: late, pending: true)) : nil
}
