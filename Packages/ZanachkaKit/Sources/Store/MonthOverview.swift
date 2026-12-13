import Domain
import Foundation
import SQLiteData

/// Everything the Month screen shows, computed once per data change so views only read it.
public struct MonthOverview: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public var id: String
        public var occurredAt: Date
        public var description: String
        public var amountMinor: Int
        public var currency: String
        public var kind: Kind
        public var categoryKey: String?
        public var isManual: Bool
        /// The other leg's currency of a bank row, e.g. USD cash from a hryvnia card.
        public var opCurrency: String?
        /// A manual entry's source holding, or the holding a withdrawal went into.
        public var holdingID: String?
        /// The investment a bank row was put into.
        public var investmentID: String?
        /// The card or holding the money came from, as people know it, e.g. "Mono Black UAH" or "Cash $".
        public var source: String?
        /// The debt a bank row repays; it then counts as neither spending nor income.
        public var debtID: String?
        /// The debt a bank row was lent or borrowed as; it then counts as a transfer too.
        public var loanDebtID: String?
        /// A manual transfer's destination holding.
        public var toHoldingID: String?
    }

    public struct Day: Sendable, Equatable, Identifiable {
        public var date: Date
        public var rows: [Row]
        public var id: Date { date }
    }

    public struct CategoryTotal: Sendable, Equatable, Identifiable {
        public var key: String
        public var spentMinor: Int
        public var count: Int
        /// The same category's spending the month before.
        public var previousMinor = 0
        /// Set while the month is in progress: `previousMinor` then covers only the same days of the month before.
        public var comparedRange: ClosedRange<Date>?
        /// The category's monthly budget, when the user set one.
        public var budgetMinor: Int?
        public var id: String { key }
    }

    public struct MonthTotal: Sendable, Equatable, Identifiable {
        public var month: MonthKey
        public var spentMinor: Int
        public var id: MonthKey { month }
    }

    public struct ReviewItem: Sendable, Equatable, Identifiable {
        public var row: Row
        /// Up to 3 likely category keys, most likely first.
        public var candidates: [String]
        /// The bank's merchant type, a hint for the on-device model.
        public var mcc: Int?
        /// The user's last choice for the same merchant; the model is not asked then.
        public var remembered: String?
        /// The last 2 choices for this merchant agree, so the card offers "Always put X in Y".
        public var offersRule = false
        public var id: String { row.id }
    }

    public var month: MonthKey
    /// In hryvnias at the NBU rate of each row's day.
    public var spentMinor: Int
    public var incomeMinor: Int
    public var previousSpentMinor: Int
    public var categories: [CategoryTotal]
    public var days: [Day]
    /// The last 6 months, oldest first, ending with `month`.
    public var history: [MonthTotal]
    public var review: [ReviewItem]
    /// The month at a glance, in hryvnias.
    public var recap: [RecapItem]
    /// Payments of this month in another currency left out of the totals: no NBU rate for their day yet.
    public var hasUncounted: Bool
    /// Every budget the user set against this month's spending: the total first, then by category key.
    public var budgets: [BudgetUse] = []
    public var totalBudget: BudgetUse? { budgets.first { $0.key == nil } }
}

/// A month's totals by category, without its rows: enough to draw its rosette beside the shown month.
public struct MonthFace: Sendable, Equatable {
    public var month: MonthKey
    public var spentMinor: Int
    public var incomeMinor: Int
    public var categories: [MonthOverview.CategoryTotal]
}

extension Store {
    public func monthOverview(_ month: MonthKey, today: Date = Date(), calendar: Calendar = .current) throws -> MonthOverview {
        let rows = try classifiedRows()
        let byMonth = Dictionary(grouping: rows) { MonthKey($0.occurredAt, calendar: calendar) }
        let current = byMonth[month] ?? []

        let days = Dictionary(grouping: current) { calendar.startOfDay(for: $0.occurredAt) }
            .map { MonthOverview.Day(date: $0.key, rows: $0.value.map(\.row).sorted { $0.occurredAt > $1.occurredAt }) }
            .sorted { $0.date > $1.date }

        let history = (0..<6).reversed().map { offset in
            let m = month.shifted(-offset)
            return MonthOverview.MonthTotal(month: m, spentMinor: Self.spent(byMonth[m] ?? []))
        }

        let byMerchant = Dictionary(grouping: rows.filter { $0.categoryKey != nil }, by: \.row.description)
        let overall = Self.frequency(rows)
        let later = Dictionary(
            try database.read { try ReviewLater.all.fetchAll($0) }.map { ($0.transactionID, $0.markedAt) }, uniquingKeysWith: max)
        let review = current
            .filter { $0.needsReview && $0.kind == .expense }
            .sorted { a, b in
                switch (later[a.row.id], later[b.row.id]) {
                case (nil, nil): a.occurredAt > b.occurredAt
                case (nil, _): true
                case (_, nil): false
                case let (x?, y?): x < y
                }
            }
            .map { Self.reviewItem($0, byMerchant: byMerchant, overall: overall) }

        var totals = Self.categoryTotals(
            current, previous: byMonth[month.shifted(-1)] ?? [], month: month, today: today, calendar: calendar)
        let spent = Self.spent(current)
        let income = Self.income(current)
        let previousSpent = Self.spent(byMonth[month.shifted(-1)] ?? [])
        let amounts = try budgetAmounts()
        for i in totals.indices { totals[i].budgetMinor = amounts[totals[i].key] }
        let spentBy = Dictionary(totals.map { ($0.key, $0.spentMinor) }, uniquingKeysWith: +)
        let budgets = amounts
            .map { key, amount in
                key == Budget.total
                    ? BudgetUse(key: nil, spentMinor: spent, budgetMinor: amount)
                    : BudgetUse(key: key, spentMinor: spentBy[key] ?? 0, budgetMinor: amount)
            }
            .sorted { ($0.key == nil ? 0 : 1, $0.key ?? "") < ($1.key == nil ? 0 : 1, $1.key ?? "") }

        return MonthOverview(
            month: month,
            spentMinor: spent,
            incomeMinor: income,
            previousSpentMinor: previousSpent,
            categories: totals,
            days: days,
            history: history,
            review: review,
            recap: Self.recap(
                month: month, spent: spent, income: income, categories: totals, budgets: budgets, rows: rows, byMonth: byMonth,
                marks: try recurringMarks(), today: today, calendar: calendar),
            hasUncounted: current.contains { ($0.kind == .expense || $0.kind == .income) && $0.uahMinor == nil },
            budgets: budgets)
    }

    // MARK: Classification

    struct Classified: Sendable {
        var row: MonthOverview.Row
        var mcc: Int?
        var needsReview: Bool
        var remembered: String?
        var rememberedTimes = 0
        /// The amount in hryvnias at the NBU rate of the row's day; nil without a rate.
        var uahMinor: Int?
        var occurredAt: Date { row.occurredAt }
        var kind: Kind { row.kind }
        var categoryKey: String? { row.categoryKey }
        var amountMinor: Int { row.amountMinor }
        var currency: String { row.currency }
    }

    /// Bank rows classified on this device, the user's decisions on top, plus manual entries.
    /// Recomputed only after the database changed.
    func classifiedRows() throws -> [Classified] {
        let version = try database.read { try Self.changeVersion($0) }
        if let cached = cache.state.withLock({ $0 }), cached.version == version { return cached.rows }
        let fresh = try computeClassifiedRows()
        cache.state.withLock { $0 = fresh }
        return fresh.rows
    }

    private static func changeVersion(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: #"SELECT "value" FROM "changeCounter""#) ?? 0
    }

    private func computeClassifiedRows() throws -> (version: Int, rows: [Classified]) {
        struct Snapshot {
            var version: Int
            var accounts: [Account], txns: [BankTransaction], decisions: [CategoryDecision], marks: [WithdrawalMark]
            var rules: [CategoryRule], manual: [ManualEntry], holdings: [Holding], rates: [NBURate]
            var repaid: [String: String]
            var loans: [String: String]
            var categories: [CustomCategory]
        }
        let snap: Snapshot = try database.read { db in
            Snapshot(
                version: try Self.changeVersion(db),
                accounts: try Account.all.fetchAll(db), txns: try BankTransaction.all.fetchAll(db),
                decisions: try CategoryDecision.all.fetchAll(db), marks: try WithdrawalMark.all.fetchAll(db),
                rules: try CategoryRule.all.fetchAll(db), manual: try ManualEntry.all.fetchAll(db),
                holdings: try Holding.all.fetchAll(db), rates: try NBURate.all.fetchAll(db),
                repaid: Dictionary(
                    try DebtRepayment.where { $0.transactionID.isNot(nil) }.fetchAll(db).compactMap { r in r.transactionID.map { ($0, r.debtID) } },
                    uniquingKeysWith: { a, _ in a }),
                loans: Dictionary(
                    try Debt.where { $0.sourceTransactionID.isNot(nil) }.fetchAll(db).compactMap { d in d.sourceTransactionID.map { ($0, d.id) } },
                    uniquingKeysWith: { a, _ in a }),
                categories: try CustomCategory.all.fetchAll(db))
        }
        let (version, accounts, txns, decisions, marks, rules, manual, holdings) =
            (snap.version, snap.accounts, snap.txns, snap.decisions, snap.marks, snap.rules, snap.manual, snap.holdings)
        let book = RateBook(snap.rates)
        let keys = CategoryKeys(snap.categories)
        let latest: [String: CategoryDecision] = Dictionary(grouping: decisions, by: \.transactionID).compactMapValues {
            guard var d = Self.current($0) else { return nil }
            d.categoryKey = keys.resolve(d.categoryKey)
            return d
        }
        let currentMarks = Dictionary(grouping: marks, by: \.transactionID).compactMapValues { Self.current($0) }
        let withdrawn = currentMarks.compactMapValues(\.holdingID)
        let invested = currentMarks.compactMapValues(\.investmentID)
        let context = ClassifyContext(
            accounts: accounts.map {
                AccountInfo(
                    id: $0.id, bank: $0.bank, currency: $0.currency, iban: $0.iban,
                    maskedPans: $0.maskedPans.split(separator: ",").map(String.init),
                    jarTitle: $0.kind == "jar" ? $0.title : nil)
            },
            rules: rules.enumerated().map { i, r in
                RuleSpec.always(
                    id: r.id, priority: i, description: r.merchant, sign: Sign(rawValue: r.sign) ?? .outgoing,
                    categoryKey: keys.resolve(r.categoryKey) ?? r.categoryKey)
            } + BuiltInCategory.merchantRules(),
            categoryType: keys.types)
        let types = context.categoryType

        let fresh = txns.map { t in
            var c = ClassTxn(
                id: t.id, accountID: t.accountID, occurredAt: t.occurredAt, description: t.description,
                counterparty: t.counterparty, counterIban: t.counterIban, mcc: t.mcc, amountMinor: t.amountMinor,
                currency: t.currency, opAmountMinor: t.opAmountMinor, opCurrency: t.opCurrency)
            if let d = latest[t.id], d.categoryKey != nil || d.kind != nil {
                c.kind = d.kind.flatMap(Kind.init) ?? d.categoryKey.flatMap { types[$0] } ?? (t.amountMinor < 0 ? .expense : .income)
                c.categoryKey = d.categoryKey
                c.categorySource = .manual
                c.needsReview = false
            }
            return c
        }
        var result = classify(fresh: fresh, pool: [], context: context).fresh
        markRefunds(&result)
        let memory = Self.merchantMemory(txns, latest: latest, keys: keys)
        for i in result.indices where result[i].categorySource == .mcc && result[i].kind == .expense {
            // The user's own choice for this merchant outranks the brand and merchant-type map; they confirm it in Review.
            if let m = memory[Self.merchantKey(result[i].description, mcc: result[i].mcc)], m.key != result[i].categoryKey {
                result[i].needsReview = true
            }
        }
        let sources = Dictionary(accounts.map { a in
            (a.id, a.bank == "monobank" && a.kind != "jar" && !a.title.isEmpty ? Self.monoCardName(type: a.title, currency: a.currency) : a.title)
        }, uniquingKeysWith: { a, _ in a })
        let holdingNames = Dictionary(holdings.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let classified = result.map { t in
            // Cash taken out into a holding is a move of the user's own money; what it buys is typed by hand.
            // A debt repayment is neither: the money was owed.
            let holdingID = withdrawn[t.id]
            let investmentID = invested[t.id]
            let debtID = snap.repaid[t.id]
            let loanID = snap.loans[t.id]
            let isTransfer = holdingID != nil || investmentID != nil || debtID != nil || loanID != nil
            let remembered = memory[Self.merchantKey(t.description, mcc: t.mcc)]
            let uah = t.opCurrency == "UAH" ? t.opAmountMinor : book.uah(t.amountMinor, t.currency, at: t.occurredAt)
            return Classified(
                row: .init(
                    id: t.id, occurredAt: t.occurredAt, description: t.description, amountMinor: t.amountMinor,
                    currency: t.currency, kind: isTransfer ? .transfer : t.kind, categoryKey: t.categoryKey,
                    isManual: false, opCurrency: t.opCurrency, holdingID: holdingID, investmentID: investmentID,
                    source: sources[t.accountID].flatMap { $0.isEmpty ? nil : $0 }, debtID: debtID, loanDebtID: loanID),
                mcc: t.mcc, needsReview: !isTransfer && t.needsReview,
                remembered: t.needsReview ? remembered?.key : nil, rememberedTimes: t.needsReview ? remembered?.times ?? 0 : 0, uahMinor: uah)
        }
        let currencies = Dictionary(holdings.map { ($0.id, $0.currency) }, uniquingKeysWith: { a, _ in a })
        let entries = manual.map { e in
            let currency = currencies[e.holdingID] ?? "UAH"
            let kind = Kind(rawValue: e.kind) ?? .expense
            let signed = kind == .income ? e.amountMinor : -e.amountMinor
            let source = kind == .transfer
                ? [holdingNames[e.holdingID], e.toHoldingID.flatMap { holdingNames[$0] }].compactMap { $0 }.joined(separator: " → ")
                : holdingNames[e.holdingID]
            return Classified(
                row: .init(
                    id: e.id, occurredAt: e.occurredAt, description: e.description, amountMinor: signed,
                    currency: currency, kind: kind, categoryKey: kind == .transfer ? nil : keys.resolve(e.categoryKey), isManual: true,
                    holdingID: e.holdingID, source: source, toHoldingID: e.toHoldingID),
                mcc: nil, needsReview: false, uahMinor: book.uah(signed, currency, at: e.occurredAt))
        }
        return (version, classified + entries)
    }

    /// Past months count only when complete: the oldest month with rows is usually where the first sync started.
    static func recap(
        month: MonthKey, spent: Int, income: Int, categories: [MonthOverview.CategoryTotal], budgets: [BudgetUse], rows: [Classified],
        byMonth: [MonthKey: [Classified]], marks: [RecurringMark], today: Date, calendar: Calendar
    ) -> [RecapItem] {
        let inProgress = MonthKey(today, calendar: calendar) == month
        let day = inProgress ? calendar.component(.day, from: today) : nil
        let oldest = byMonth.keys.min()
        let complete = (1...3).map { month.shifted(-$0) }.filter { $0 != oldest }
        let past = complete.compactMap { m -> PastMonth? in
            guard let monthRows = byMonth[m] else { return nil }
            var total = 0, byDay = 0
            var categories: [String: Int] = [:], categoriesByDay: [String: Int] = [:]
            for r in monthRows where r.kind == .expense {
                guard let uah = r.uahMinor else { continue }
                total -= uah
                categories[r.categoryKey ?? "other", default: 0] -= uah
                if let day, calendar.component(.day, from: r.occurredAt) <= day {
                    byDay -= uah
                    categoriesByDay[r.categoryKey ?? "other", default: 0] -= uah
                }
            }
            return total > 0 ? PastMonth(spentMinor: total, spentByDayMinor: byDay, categories: categories, categoriesByDay: categoriesByDay) : nil
        }
        let out = outRows(rows)
        let regulars = recurring(out, marks: marks, month: month, today: today, calendar: calendar)
        let due = inProgress
            ? regulars
                .filter { $0.status != .paid }
                .reduce((count: 0, minor: 0)) { ($0.count + 1, $0.minor + max($1.amount - $1.paid, 0)) }
            : nil
        let payments = { (m: MonthKey, kind: Kind) in
            (byMonth[m] ?? []).compactMap { r -> RecapPayment? in
                guard r.kind == kind, let uah = r.uahMinor, kind == .expense ? uah < 0 : uah > 0 else { return nil }
                return RecapPayment(description: r.row.description, categoryKey: r.categoryKey, minor: abs(uah), occurredAt: r.occurredAt)
            }
        }
        let spending = payments(month, .expense)
        let signals = [
            bigPurchase(spending, history: complete.flatMap { payments($0, .expense) }),
            regularPayment(
                out, regulars: regulars, ignored: Set(marks.filter(\.isIgnored).map { Recurring.key($0.name) }), month: month, today: today,
                calendar: calendar),
            mostVisited(spending.filter { !$0.description.isEmpty }),
            incomeTiming((-3...0).flatMap { payments(month.shifted($0), .income) }, month: month, today: today, calendar: calendar),
        ].compactMap { $0 }
        let start = month.interval(in: calendar).start
        return recapItems(
            spent: spent, income: income, categories: categories.map { ($0.key, $0.spentMinor) }, past: past, day: day, due: due,
            budgets: budgets, monthDays: calendar.range(of: .day, in: .month, for: start)?.count ?? 30, signals: signals)
    }

    static func spent(_ rows: [Classified]) -> Int {
        -rows.filter { $0.kind == .expense }.compactMap(\.uahMinor).reduce(0, +)
    }

    static func reviewItem(_ r: Classified, byMerchant: [String: [Classified]], overall: [String]) -> MonthOverview.ReviewItem {
        MonthOverview.ReviewItem(
            row: r.row, candidates: candidates(for: r, byMerchant: byMerchant, overall: overall), mcc: r.mcc,
            remembered: r.remembered, offersRule: r.rememberedTimes >= 2)
    }

    /// A merchant is its description and merchant type, so one name on two kinds of shop stays apart.
    static func merchantKey(_ description: String, mcc: Int?) -> String {
        "\(description.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(mcc.map(String.init) ?? "")"
    }

    /// Per merchant, the category of the user's latest choice and how many choices in a row, latest first, agree with it.
    static func merchantMemory(
        _ txns: [BankTransaction], latest: [String: CategoryDecision], keys: CategoryKeys
    ) -> [String: (key: String, times: Int)] {
        let chosen = txns.compactMap { t -> (merchant: String, key: String, at: Date)? in
            guard t.amountMinor < 0, let d = latest[t.id], d.kind == nil, let key = d.categoryKey, keys.isExpense(key)
            else { return nil }
            return (merchantKey(t.description, mcc: t.mcc), key, d.decidedAt)
        }
        return Dictionary(grouping: chosen, by: \.merchant).mapValues { choices in
            let keys = choices.sorted { $0.at > $1.at }.map(\.key)
            return (keys[0], keys.prefix { $0 == keys[0] }.count)
        }
    }

    /// The user's last choice for the merchant, then categories it got before, then its merchant type, then the most used ones.
    static func candidates(for r: Classified, byMerchant: [String: [Classified]], overall: [String]) -> [String] {
        var keys: [String] = []
        // Keys here are resolved already, so a user's category is one that exists.
        let add = { (k: String) in if !keys.contains(k), BuiltInCategory.types[k] == .expense || CustomCategories.isCustom(k) { keys.append(k) } }
        r.remembered.map(add)
        frequency((byMerchant[r.row.description] ?? []).filter { $0.row.id != r.row.id }).forEach(add)
        if let mcc = r.mcc, let entry = BuiltInCategory.merchantMap.first(where: { $0.mcc.contains(mcc) }) { add(entry.key) }
        overall.forEach(add)
        BuiltInCategory.expense.forEach(add)
        return Array(keys.prefix(3))
    }

    private static func frequency(_ rows: [Classified]) -> [String] {
        Dictionary(grouping: rows.compactMap(\.categoryKey), by: { $0 })
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
            .map(\.key)
    }
}

/// One category across the last 6 months, with the chosen month's rows.
public struct CategoryDetail: Sendable, Equatable {
    public var key: String
    public var month: MonthKey
    /// Oldest first, ending with `month`.
    public var history: [MonthOverview.MonthTotal]
    public var days: [MonthOverview.Day]
    /// The category's monthly budget, when the user set one.
    public var budgetMinor: Int?
}

extension Store {
    /// Spending only; uncategorized expenses count as "other", as on the category cards.
    public func categoryDetail(_ key: String, month: MonthKey, calendar: Calendar = .current) throws -> CategoryDetail {
        let rows = try classifiedRows().filter { $0.kind == .expense && ($0.categoryKey ?? "other") == key }
        let byMonth = Dictionary(grouping: rows) { MonthKey($0.occurredAt, calendar: calendar) }
        let history = (0..<6).reversed().map { offset in
            let m = month.shifted(-offset)
            return MonthOverview.MonthTotal(month: m, spentMinor: Self.spent(byMonth[m] ?? []))
        }
        let days = Dictionary(grouping: byMonth[month] ?? []) { calendar.startOfDay(for: $0.occurredAt) }
            .map { MonthOverview.Day(date: $0.key, rows: $0.value.map(\.row).sorted { $0.occurredAt > $1.occurredAt }) }
            .sorted { $0.date > $1.date }
        return CategoryDetail(key: key, month: month, history: history, days: days, budgetMinor: try budgetAmounts()[key])
    }

    /// What a month's rosette needs, for months beside the shown one; one pass over the rows for all of them.
    public func monthFaces(_ months: [MonthKey], today: Date = Date(), calendar: Calendar = .current) throws -> [MonthFace] {
        let wanted = Set(months.flatMap { [$0, $0.shifted(-1)] })
        let byMonth = Dictionary(grouping: try classifiedRows().filter { wanted.contains(MonthKey($0.occurredAt, calendar: calendar)) }) {
            MonthKey($0.occurredAt, calendar: calendar)
        }
        return months.map { m in
            let current = byMonth[m] ?? []
            return MonthFace(
                month: m, spentMinor: Self.spent(current), incomeMinor: Self.income(current),
                categories: Self.categoryTotals(current, previous: byMonth[m.shifted(-1)] ?? [], month: m, today: today, calendar: calendar))
        }
    }

    /// Spending per category, most spent first, each with the month before's; a month in progress is compared with
    /// the same days of the month before, not all of it.
    static func categoryTotals(
        _ current: [Classified], previous: [Classified], month: MonthKey, today: Date, calendar: Calendar
    ) -> [MonthOverview.CategoryTotal] {
        var range: ClosedRange<Date>?
        var previous = previous
        if MonthKey(today, calendar: calendar) == month {
            let start = month.shifted(-1).interval(in: calendar).start
            let length = calendar.range(of: .day, in: .month, for: start)?.count ?? 31
            let day = min(calendar.component(.day, from: today), length)
            range = start...(calendar.date(byAdding: .day, value: day - 1, to: start) ?? start)
            previous = previous.filter { calendar.component(.day, from: $0.occurredAt) <= day }
        }
        var categories: [String: (sum: Int, count: Int)] = [:]
        for r in current where r.kind == .expense {
            guard let uah = r.uahMinor else { continue }
            categories[r.categoryKey ?? "other", default: (0, 0)].sum -= uah
            categories[r.categoryKey ?? "other", default: (0, 0)].count += 1
        }
        var before: [String: Int] = [:]
        for r in previous where r.kind == .expense {
            if let uah = r.uahMinor { before[r.categoryKey ?? "other", default: 0] -= uah }
        }
        return categories.map {
            MonthOverview.CategoryTotal(key: $0.key, spentMinor: $0.value.sum, count: $0.value.count, previousMinor: before[$0.key] ?? 0,
                comparedRange: range)
        }
            .sorted { ($0.spentMinor, $1.key) > ($1.spentMinor, $0.key) }
    }

    static func income(_ rows: [Classified]) -> Int {
        rows.filter { $0.kind == .income }.compactMap(\.uahMinor).reduce(0, +)
    }

    /// Months that have bank rows or manual entries, newest first.
    public func monthsWithData(calendar: Calendar = .current) throws -> [MonthKey] {
        Set(try classifiedRows().map { MonthKey($0.occurredAt, calendar: calendar) }).sorted(by: >)
    }

    /// Rows whose description contains `text`, or whose category is in `categoryKeys` (names are localized by the caller), newest day first.
    /// `only` limits results to those categories (search tokens); the text then narrows them further.
    /// Latin text also finds Cyrillic names, so "Silpo" finds "Сільпо".
    public func search(_ text: String, categoryKeys: Set<String> = [], only: Set<String> = [], limit: Int = 300) throws -> [MonthOverview.Day] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty || !only.isEmpty else { return [] }
        let calendar = Calendar.current
        let latin = query.unicodeScalars.contains { $0.properties.isAlphabetic && $0.isASCII } ? Self.latinFold(query) : nil
        func matches(_ row: MonthOverview.Row) -> Bool {
            if query.isEmpty { return true }
            if row.description.localizedStandardContains(query) || row.categoryKey.map(categoryKeys.contains) == true { return true }
            guard let latin, !row.description.unicodeScalars.allSatisfy(\.isASCII) else { return false }
            return Self.latinFold(row.description).contains(latin)
        }
        let hits = try classifiedRows()
            .map(\.row)
            .filter { (only.isEmpty || $0.categoryKey.map(only.contains) == true) && matches($0) }
            .sorted { $0.occurredAt > $1.occurredAt }
            .prefix(limit)
        return Dictionary(grouping: hits) { calendar.startOfDay(for: $0.occurredAt) }
            .map { MonthOverview.Day(date: $0.key, rows: $0.value) }
            .sorted { $0.date > $1.date }
    }

    /// Latin letters without accents, soft signs or apostrophes, lowercased: "Сільпо" becomes "silpo".
    static func latinFold(_ text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        return latin.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " ") }
    }

    /// The categories and merchants of spending used most often, for search suggestions; ties go alphabetically.
    public func frequentSpending(limit: Int = 5) throws -> (categoryKeys: [String], merchants: [String]) {
        var categories: [String: Int] = [:]
        var merchants: [String: Int] = [:]
        for r in try classifiedRows() where r.kind == .expense {
            if let key = r.categoryKey { categories[key, default: 0] += 1 }
            if !r.row.description.isEmpty { merchants[r.row.description, default: 0] += 1 }
        }
        func top(_ counts: [String: Int]) -> [String] {
            counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(limit).map(\.key)
        }
        return (top(categories), top(merchants))
    }
}
