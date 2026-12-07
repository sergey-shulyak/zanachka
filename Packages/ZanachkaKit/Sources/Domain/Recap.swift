/// One insight of the month's recap; every number is computed here, never by a model.
public struct RecapItem: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// The month in progress: spent so far against the usual spend by the same day.
        case pace(minor: Int, usualMinor: Int)
        /// A finished month against the usual month.
        case total(minor: Int, usualMinor: Int)
        case kept(incomeMinor: Int, spentMinor: Int)
        case above(key: String, minor: Int, usualMinor: Int)
        case below(key: String, minor: Int, usualMinor: Int)
        /// Regular payments of this month not paid yet.
        case due(count: Int, minor: Int)
        /// A category's spending, or all of it when `key` is nil, at 80% of its monthly budget or more.
        /// `daysLeft` counts today, while the month is in progress.
        case budget(key: String?, minor: Int, budgetMinor: Int, daysLeft: Int?)
        /// Under 80% of the budget, but at this month's pace so far it goes over by the month's end.
        case budgetPace(key: String?, minor: Int, budgetMinor: Int)
        /// The one or two categories behind most of the change against usual; `more` is the change's direction.
        case drivers(keys: [String], more: Bool)
        /// One payment far above the category's usual single payment.
        case bigPurchase(key: String, minor: Int, usualMinor: Int)
        /// A payment that became regular this month: first paid last month, paid again this month. `name` stays on device.
        case newRegular(name: String, key: String?, minor: Int)
        /// A regular payment whose amount this month differs from its last one.
        case regularChanged(name: String, key: String?, minor: Int, previousMinor: Int)
        /// Regular payments still due against income not spent yet (income minus spending so far), never a balance.
        case bills(dueMinor: Int, leftMinor: Int)
        /// The merchant visited most this month. `name` stays on device.
        case visits(name: String, key: String?, count: Int, minor: Int)
        /// The main regular income landed `days` later (negative: earlier) than its usual day; `pending` while it hasn't come.
        case incomeTiming(days: Int, pending: Bool)
    }

    public var id: String
    public var kind: Kind

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

/// A complete month before the one shown, in hryvnia minor units.
public struct PastMonth: Sendable, Equatable {
    public var spentMinor: Int
    /// Spent up to and including the shown month's day, for the pace of a month in progress.
    public var spentByDayMinor: Int
    public var categories: [String: Int]
    /// `categories` up to and including the shown month's day.
    public var categoriesByDay: [String: Int]

    public init(spentMinor: Int, spentByDayMinor: Int, categories: [String: Int], categoriesByDay: [String: Int] = [:]) {
        self.spentMinor = spentMinor
        self.spentByDayMinor = spentByDayMinor
        self.categories = categories
        self.categoriesByDay = categoriesByDay
    }
}

/// At most 5 insights, most telling first (see `rank`): pace or total, budgets near or over, categories above usual,
/// what was kept, what is still due, a category below usual, plus `signals` found elsewhere (`bigPurchase`,
/// `regularPayment`, `mostVisited`, `incomeTiming`). Only what Month does not already show. "Usual" is the median of
/// `past`, so one odd month doesn't skew it. `day` is today's day of month while the month is in progress, nil once
/// it is over; `monthDays` is the month's length.
public func recapItems(
    spent: Int, income: Int, categories: [(key: String, minor: Int)], past: [PastMonth], day: Int?, due: (count: Int, minor: Int)?,
    budgets: [BudgetUse] = [], monthDays: Int = 30, signals: [RecapItem] = []
) -> [RecapItem] {
    guard spent > 0 || income > 0 else { return [] }
    var items: [RecapItem] = []
    let comparable = past.count >= 2
    var overall: (minor: Int, usual: Int)?
    if comparable, let day {
        let usual = median(past.map(\.spentByDayMinor))
        // The first days of a month swing too much to call a pace.
        if day >= 5, usual > 0 {
            items.append(.init(id: "pace", kind: .pace(minor: spent, usualMinor: usual)))
            overall = (spent, usual)
        }
    } else if comparable {
        let usual = median(past.map(\.spentMinor))
        if usual > 0 {
            items.append(.init(id: "total", kind: .total(minor: spent, usualMinor: usual)))
            overall = (spent, usual)
        }
    }
    let budgeted = budgetItems(budgets, day: day, monthDays: monthDays)
    items += budgeted
    let usual = { (key: String) in comparable ? median(past.map { $0.categories[key] ?? 0 }) : 0 }
    // A quarter above the usual and at least 500 ₴, so small categories don't flag on noise.
    let above = categories
        .map { (key: $0.key, minor: $0.minor, usual: usual($0.key)) }
        .filter { $0.usual > 0 && $0.minor * 4 >= $0.usual * 5 && $0.minor - $0.usual >= 50_000 }
        .filter { c in !budgeted.contains { $0.id == "budget.\(c.key)" } }
        .sorted { $0.minor - $0.usual > $1.minor - $1.usual }
    for c in above.prefix(2) { items.append(.init(id: "above.\(c.key)", kind: .above(key: c.key, minor: c.minor, usualMinor: c.usual))) }
    if income > 0 { items.append(.init(id: "kept", kind: .kept(incomeMinor: income, spentMinor: spent))) }
    if day != nil, let due, due.count > 0 {
        // Against income not spent yet, once the bills take half of it or more; the plain line otherwise.
        let left = income - spent
        if income > 0, left > 0, due.minor * 2 > left {
            items.append(.init(id: "bills", kind: .bills(dueMinor: due.minor, leftMinor: left)))
        } else {
            items.append(.init(id: "due", kind: .due(count: due.count, minor: due.minor)))
        }
    }
    // Only once the month is over: in progress, every category is still below its full month.
    if day == nil, comparable {
        let spentBy = Dictionary(categories.map { ($0.key, $0.minor) }, uniquingKeysWith: +)
        let keys = Set(past.flatMap(\.categories.keys))
        let below = keys
            .map { (key: $0, minor: spentBy[$0] ?? 0, usual: usual($0)) }
            .filter { $0.usual >= 100_000 && $0.minor * 4 <= $0.usual * 3 && $0.usual - $0.minor >= 50_000 }
            .sorted { ($0.usual - $0.minor, $1.key) > ($1.usual - $1.minor, $0.key) }
        if let c = below.first { items.append(.init(id: "below.\(c.key)", kind: .below(key: c.key, minor: c.minor, usualMinor: c.usual))) }
    }
    if let overall, let found = drivers(overall, categories: categories, past: past, byDay: day != nil),
        case .drivers(let keys, _) = found, !Set(keys).isSubset(of: items.compactMap(\.kind.categoryKey))
    {
        items.append(.init(id: "drivers", kind: found))
    }
    items += signals
    return Array(items.enumerated().sorted { ($0.element.kind.rank, $0.offset) < ($1.element.kind.rank, $1.offset) }.map(\.element).prefix(5))
}

/// The one or two categories that moved the same way as the whole month and explain most of it: one at half of the
/// change or more, else two at 60% together (the second at a fifth or more). Each moved 500 ₴ or more; nil within 10%.
func drivers(_ overall: (minor: Int, usual: Int), categories: [(key: String, minor: Int)], past: [PastMonth], byDay: Bool) -> RecapItem.Kind? {
    let change = overall.minor - overall.usual
    guard abs(change) * 10 >= overall.usual else { return nil }
    let spentBy = Dictionary(categories.map { ($0.key, $0.minor) }, uniquingKeysWith: +)
    let keys = Set(spentBy.keys).union(past.flatMap { (byDay ? $0.categoriesByDay : $0.categories).keys })
    let moved = keys
        .map { key in (key: key, delta: (spentBy[key] ?? 0) - median(past.map { (byDay ? $0.categoriesByDay : $0.categories)[key] ?? 0 })) }
        .filter { ($0.delta > 0) == (change > 0) && abs($0.delta) >= 50_000 }
        .sorted { (abs($0.delta), $1.key) > (abs($1.delta), $0.key) }
    guard let first = moved.first else { return nil }
    let whole = abs(change)
    if abs(first.delta) * 2 >= whole { return .drivers(keys: [first.key], more: change > 0) }
    if moved.count > 1, (abs(first.delta) + abs(moved[1].delta)) * 10 >= whole * 6, abs(moved[1].delta) * 5 >= whole {
        return .drivers(keys: [first.key, moved[1].key], more: change > 0)
    }
    return nil
}

extension RecapItem.Kind {
    /// Reading order before the model's: the month's pace, budgets (decided 7h), then what needs action or explains the
    /// month, then the rest. Bills that outrun income not spent yet rank right after budgets.
    var rank: Int {
        switch self {
        case .pace, .total: 0
        case .budget, .budgetPace: 1
        case .bills(let due, let left): due > left ? 2 : 8
        case .drivers: 3
        case .above: 4
        case .bigPurchase: 5
        case .regularChanged, .newRegular: 6
        case .kept: 7
        case .due: 8
        case .incomeTiming: 9
        case .below: 10
        case .visits: 11
        }
    }

    /// The category an item names, so the drivers line doesn't repeat it.
    var categoryKey: String? {
        switch self {
        case .above(let key, _, _), .below(let key, _, _): key
        case .budget(let key, _, _, _), .budgetPace(let key, _, _): key
        default: nil
        }
    }
}

/// Up to 2 budget insights: the total first, then the most used. A pace is called from the 5th, as the month's pace is.
func budgetItems(_ budgets: [BudgetUse], day: Int?, monthDays: Int) -> [RecapItem] {
    let flagged = budgets.compactMap { b -> (use: BudgetUse, item: RecapItem)? in
        guard b.budgetMinor > 0 else { return nil }
        let id = b.key.map { "budget.\($0)" } ?? "budget"
        if b.level != .fine {
            let left = day.map { max(monthDays - $0 + 1, 1) }
            return (b, .init(id: id, kind: .budget(key: b.key, minor: b.spentMinor, budgetMinor: b.budgetMinor, daysLeft: left)))
        }
        if let day, day >= 5, b.spentMinor * monthDays > b.budgetMinor * day {
            return (b, .init(id: id, kind: .budgetPace(key: b.key, minor: b.spentMinor, budgetMinor: b.budgetMinor)))
        }
        return nil
    }
    return flagged
        .sorted { a, b in
            if (a.use.key == nil) != (b.use.key == nil) { return a.use.key == nil }
            return (a.use.share, b.use.key ?? "") > (b.use.share, a.use.key ?? "")
        }
        .prefix(2)
        .map(\.item)
}
