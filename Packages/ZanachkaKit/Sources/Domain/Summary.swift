import Foundation

public struct SummaryTotals: Sendable {
    public var income: Int
    public var spending: Int
    public var balance: Int
    public var savingsRate: Double?

    public init(income: Int, spending: Int, balance: Int, savingsRate: Double?) {
        self.income = income
        self.spending = spending
        self.balance = balance
        self.savingsRate = savingsRate
    }
}

public struct CategoryRow: Sendable {
    public var name: String
    public var budget: Int?
    public var sum: Int
    public var count: Int

    public init(name: String, budget: Int?, sum: Int, count: Int) {
        self.name = name
        self.budget = budget
        self.sum = sum
        self.count = count
    }
}

/// A row of the month; the caller converts it to hryvnias at the NBU rate of its day first.
public struct SummaryTxn: Sendable {
    public var occurredAt: Date
    public var description: String
    public var uahMinor: Int
    public var kind: Kind

    public init(occurredAt: Date, description: String, uahMinor: Int, kind: Kind) {
        self.occurredAt = occurredAt
        self.description = description
        self.uahMinor = uahMinor
        self.kind = kind
    }
}

/// Every number a recap may quote, already computed and formatted.
public struct MonthFacts: Codable, Sendable, Equatable {
    public struct Totals: Codable, Sendable, Equatable {
        public var income, spending, balance: String
        public var savingsRate: String?
    }
    public struct Previous: Codable, Sendable, Equatable {
        public var income, spending, balance, spendingChange: String
    }
    public struct Category: Codable, Sendable, Equatable {
        public var name, spent: String
        public var budget, ofBudget, overBudgetBy: String?
        public var previousMonth, change, twoMonthAverageBefore, vsAverage: String
        public var transactions: Int
    }
    public struct Income: Codable, Sendable, Equatable {
        public var name, amount: String
    }
    public struct Merchant: Codable, Sendable, Equatable {
        public var description, spent: String
        public var transactions: Int
    }
    public struct Expense: Codable, Sendable, Equatable {
        public var date, description, amount: String
    }

    public var month: String
    public var totals: Totals
    public var previousMonth: Previous
    public var categories: [Category]
    public var incomeSources: [Income]
    public var topMerchants: [Merchant]
    public var largestExpenses: [Expense]
}

public func buildFacts(
    month: MonthKey,
    current: (totals: SummaryTotals, expenses: [CategoryRow], income: [CategoryRow], txns: [SummaryTxn]),
    previous: (totals: SummaryTotals, expenses: [CategoryRow]),
    beforePrevious: [CategoryRow],
    calendar: Calendar,
    locale: Locale
) -> MonthFacts {
    let uah = { (minor: Int) in "\(formatMinor(minor, locale: locale)) UAH" }
    let pct = { (x: Double) in "\(roundHalfUp(x * 100))%" }
    let prevSpent = Dictionary(previous.expenses.map { ($0.name, $0.sum) }, uniquingKeysWith: +)
    let prev2Spent = Dictionary(beforePrevious.map { ($0.name, $0.sum) }, uniquingKeysWith: +)
    let average = { (name: String) in roundHalfUp(Double(prevSpent[name, default: 0] + prev2Spent[name, default: 0]) / 2) }
    let spending = current.txns.filter { $0.kind == .expense }
    var merchantOrder: [String] = []
    var merchants: [String: (sum: Int, count: Int)] = [:]
    for t in spending {
        if merchants[t.description] == nil { merchantOrder.append(t.description) }
        merchants[t.description, default: (0, 0)].sum -= t.uahMinor
        merchants[t.description, default: (0, 0)].count += 1
    }
    let dateStyle = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
    let t = current.totals
    return MonthFacts(
        month: month.description,
        totals: .init(
            income: uah(t.income), spending: uah(t.spending), balance: uah(t.balance),
            savingsRate: t.savingsRate.map(pct)),
        previousMonth: .init(
            income: uah(previous.totals.income), spending: uah(previous.totals.spending),
            balance: uah(previous.totals.balance), spendingChange: uah(t.spending - previous.totals.spending)),
        categories: current.expenses
            .filter { $0.count > 0 || prevSpent[$0.name, default: 0] > 0 }
            .map { c in
                let budget = c.budget.flatMap { $0 == 0 ? nil : $0 }
                return .init(
                    name: c.name, spent: uah(c.sum), budget: budget.map(uah),
                    ofBudget: budget.map { pct(Double(c.sum) / Double($0)) },
                    overBudgetBy: budget.flatMap { c.sum > $0 ? uah(c.sum - $0) : nil },
                    previousMonth: uah(prevSpent[c.name, default: 0]),
                    change: uah(c.sum - prevSpent[c.name, default: 0]),
                    twoMonthAverageBefore: uah(average(c.name)),
                    vsAverage: uah(c.sum - average(c.name)),
                    transactions: c.count)
            },
        incomeSources: current.income.map { .init(name: $0.name, amount: uah($0.sum)) },
        topMerchants: merchantOrder.enumerated()
            .sorted { (merchants[$1.element]!.sum, $0.offset) < (merchants[$0.element]!.sum, $1.offset) }
            .prefix(5)
            .map { .init(description: $0.element, spent: uah(merchants[$0.element]!.sum), transactions: merchants[$0.element]!.count) },
        largestExpenses: spending.enumerated()
            .sorted { ($0.element.uahMinor, $0.offset) < ($1.element.uahMinor, $1.offset) }
            .prefix(5)
            .map { .init(date: $0.element.occurredAt.formatted(dateStyle), description: $0.element.description, amount: uah(-$0.element.uahMinor)) })
}

nonisolated(unsafe) private let number = /\d[\d\s\u{00A0}\u{202F}]*(?:[.,]\d+)?/

private func normalize(_ s: Substring) -> String {
    var out = s.filter { !$0.isWhitespace }
    if let comma = out.firstIndex(of: ",") { out.replaceSubrange(comma...comma, with: ".") }
    return out
}

/// Numbers in the text that the facts don't contain; small counts are allowed.
public func unknownNumbers(_ text: String, facts: MonthFacts) -> [String] {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    let json = String(decoding: (try? encoder.encode(facts)) ?? Data(), as: UTF8.self)
    let known = Set(json.matches(of: number).map { normalize($0.output) })
    return text.matches(of: number)
        .map { normalize($0.output) }
        .filter { !$0.isEmpty && !known.contains($0) && !((Double($0) ?? .infinity) <= 12) }
}
