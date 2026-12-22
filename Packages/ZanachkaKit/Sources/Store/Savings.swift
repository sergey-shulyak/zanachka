import Domain
import Foundation
import SQLiteData

/// Everything the Savings screen shows, computed once per data change.
public struct SavingsOverview: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        /// Own money: the balance minus the credit line; negative when credit is used.
        public var minor: Int
        public var currency: String
        /// The bank's credit line behind the balance; 0 when none.
        public var creditLimitMinor = 0
        /// monobank's card type, e.g. fop; nil for jars, holdings and other banks.
        public var cardType: String?
        public var investmentKind: InvestmentKind? = nil
        /// A card typed by hand; it opens the holding page.
        public var isManualCard = false
    }

    /// In UAH at the NBU rate; amounts without a rate (coins, rates not loaded) are listed but not added.
    public var totalMinor: Int
    public var hasUncounted: Bool
    public var cards: [Item]
    public var jars: [Item]
    public var holdings: [Item]
    public var investments: [Item] = []
    /// The investments' part of the total, in UAH; the headline shows it as its own line.
    public var investmentsMinor = 0
    /// NBU rates in effect today for the currencies above; USD and EUR when there are none.
    public var rates: [NBURate] = []
    /// Binance prices of the coins above.
    public var prices: [CryptoPrice] = []
    /// Hryvnias per dollar and per euro in effect today, for the headline's display currency.
    public var displayRates: [String: Double] = [:]
}

public struct HoldingDetail: Sendable, Equatable {
    public struct Value: Sendable, Equatable, Identifiable {
        public var id: String
        public var minor: Int
        public var recordedAt: Date
    }

    public var holding: Holding
    /// As typed, credit line included.
    public var balanceMinor: Int
    /// Typed values, newest first.
    public var history: [Value]
}

public struct InvestmentDetail: Sendable, Equatable {
    /// A bank payment put into the investment.
    public struct Payment: Sendable, Equatable, Identifiable {
        public var id: String
        public var description: String
        public var occurredAt: Date
        /// What it adds, in the investment's currency; nil without a rate.
        public var minor: Int?
        /// What left the card.
        public var paidMinor: Int
        public var paidCurrency: String
        /// False once a value typed later has replaced it.
        public var counts: Bool
    }

    public var investment: Investment
    public var valueMinor: Int
    /// Typed values, newest first.
    public var history: [HoldingDetail.Value]
    /// Newest first.
    public var payments: [Payment]
}

extension Store {
    /// `cards` limits monobank cards to the stable ids of those the user chose; nil means all. Jars always count.
    /// Without `investments` they are neither listed nor counted.
    public func savingsOverview(at date: Date = Date(), cards chosen: Set<String>? = nil, investments includesInvestments: Bool = true) throws -> SavingsOverview {
        let accounts = try accounts()
        // One read for every holding, so the pool is waited on once.
        let allHeld = try database.read { db in
            try Holding.order(by: \.createdAt).fetchAll(db).map { h -> SavingsOverview.Item in
                let limit = h.kind == "card" ? h.creditLimitMinor : 0
                let balance = try Self.balance(of: h.id, at: date, in: db)
                return SavingsOverview.Item(
                    id: h.id, name: h.name, minor: balance - limit, currency: h.currency, creditLimitMinor: limit, cardType: nil,
                    isManualCard: h.kind == "card")
            }
        }
        let held = allHeld.filter { !$0.isManualCard }
        let invested = !includesInvestments ? [] : try database.read { db in
            try Investment.order(by: \.createdAt).fetchAll(db).map {
                SavingsOverview.Item(
                    id: $0.id, name: $0.name, minor: try Self.value(of: $0.id, at: date, in: db), currency: $0.currency, cardType: nil,
                    investmentKind: InvestmentKind(rawValue: $0.kind) ?? .other)
            }
        }
        let item = { (a: Account) in SavingsOverview.Item(id: a.id, name: a.title, minor: a.balanceMinor - a.creditLimitMinor, currency: a.currency, creditLimitMinor: a.creditLimitMinor, cardType: nil)
        }
        let cardAccounts = accounts.filter { $0.kind != "jar" && ($0.bank != "monobank" || chosen?.contains($0.id) ?? true) }
        let cards = cardAccounts.map { a in
            var i = item(a)
            if a.bank == "monobank" {
                i.name = Self.monoCardName(type: a.title, currency: a.currency)
                i.cardType = a.title
            }
            return i
        } + allHeld.filter(\.isManualCard)
        let jars = accounts.filter { $0.kind == "jar" }.map(item)
        let converted = try (cards + jars + held).map { try uahMinor($0.minor, currency: $0.currency, at: date) }
        let investedUAH = try invested.map { try uahMinor($0.minor, currency: $0.currency, at: date) }
        let investmentsMinor = investedUAH.compactMap { $0 }.reduce(0, +)
        let today = FX.nbuDate(date)
        let used = Set((cards + jars + held + invested).map(\.currency))
        let coins = used.intersection(Self.pricedCoins)
        // A coin is valued in dollars, so the dollar rate is shown with it.
        let currencies = Set(used.map(FX.nbuCurrency)).subtracting(["UAH"]).subtracting(coins).union(coins.isEmpty ? [] : ["USD"]).sorted()
        var rates = try currencies.compactMap { try latestRate($0, onOrBefore: today) }
        if rates.isEmpty { rates = try ["USD", "EUR"].compactMap { try latestRate($0, onOrBefore: today) } }
        return SavingsOverview(
            totalMinor: converted.compactMap { $0 }.reduce(0, +) + investmentsMinor,
            hasUncounted: (converted + investedUAH).contains(nil),
            cards: cards, jars: jars, holdings: held, investments: invested, investmentsMinor: investmentsMinor, rates: rates,
            prices: try cryptoPrices().filter { coins.contains($0.id) },
            displayRates: Dictionary(uniqueKeysWithValues: try DisplayCurrency.allCases.dropFirst().map(\.rawValue).compactMap { c in try rate(c, on: today).map { (c, $0) } }))
    }

    /// "Mono Black USD": monobank's card type as people know it, plus the currency.
    public static func monoCardName(type: String, currency: String) -> String {
        let known = ["black": "Black", "white": "White", "platinum": "Platinum", "iron": "Iron", "fop": "FOP",
                     "yellow": "Yellow", "eAid": "eAid", "madeInUkraine": "Made in Ukraine"]
        return "Mono \(known[type] ?? type.prefix(1).uppercased() + type.dropFirst()) \(currency)"
    }

    public func holdings() throws -> [Holding] {
        try database.read { try Holding.order(by: \.createdAt).fetchAll($0) }
    }

    public func holdingDetail(_ id: String, at date: Date = Date()) throws -> HoldingDetail? {
        guard let holding = try database.read({ try Holding.find(id).fetchOne($0) }) else { return nil }
        let values = try database.read { db in
            try HoldingValue.where { $0.holdingID.eq(id) }.order { $0.recordedAt.desc() }.fetchAll(db)
        }
        return HoldingDetail(
            holding: holding, balanceMinor: try balance(of: id, at: date),
            history: values.map { .init(id: $0.id, minor: $0.amountMinor, recordedAt: $0.recordedAt) })
    }

    /// What deleting a holding takes with it, so the user is told before.
    public struct HoldingUsage: Sendable, Equatable {
        public var entries: Int
        public var withdrawals: Int
    }

    public func holdingUsage(_ id: String) throws -> HoldingUsage {
        try database.read { db in
            let marks = Dictionary(grouping: try WithdrawalMark.all.fetchAll(db), by: \.transactionID).values.compactMap { Self.current($0) }
            return HoldingUsage(
                entries: try ManualEntry.where { $0.holdingID.eq(id) || $0.toHoldingID.eq(id) }.fetchCount(db),
                withdrawals: marks.filter { $0.holdingID == id }.count)
        }
    }

    public func setCreditLimit(_ id: String, minor: Int) throws {
        try database.write { db in
            guard var h = try Holding.find(id).fetchOne(db) else { return }
            h.creditLimitMinor = minor
            try Holding.upsert { h }.execute(db)
        }
    }

    public func renameHolding(_ id: String, to name: String) throws {
        try database.write { db in
            guard var h = try Holding.find(id).fetchOne(db) else { return }
            h.name = name
            try Holding.upsert { h }.execute(db)
        }
    }

    /// Its values and the payments typed from it go with it; bank rows marked as withdrawals into it
    /// get a new mark without a holding, so they count as spending or income again.
    public func deleteHolding(_ id: String, at date: Date = Date()) throws {
        try database.write { db in
            for rows in Dictionary(grouping: try WithdrawalMark.all.fetchAll(db), by: \.transactionID).values {
                guard let current = Self.current(rows), current.holdingID == id else { continue }
                let m = WithdrawalMark(
                    id: UUID().uuidString, transactionID: current.transactionID, holdingID: nil,
                    replaces: Self.replacing(Self.heads(rows)), decidedAt: date)
                try WithdrawalMark.insert { m }.execute(db)
            }
            try ManualEntry.where { $0.holdingID.eq(id) || $0.toHoldingID.eq(id) }.delete().execute(db)
            try HoldingValue.where { $0.holdingID.eq(id) }.delete().execute(db)
            try Holding.find(id).delete().execute(db)
        }
    }

    // MARK: Investments

    public func renameInvestment(_ id: String, to name: String) throws {
        try database.write { db in
            guard var i = try Investment.find(id).fetchOne(db) else { return }
            i.name = name
            try Investment.upsert { i }.execute(db)
        }
    }

    public struct InvestmentUsage: Sendable, Equatable {
        public var payments: Int
    }

    public func investments() throws -> [Investment] {
        try database.read { try Investment.order(by: \.createdAt).fetchAll($0) }
    }

    public func investmentUsage(_ id: String) throws -> InvestmentUsage {
        try database.read { db in
            let marks = Dictionary(grouping: try WithdrawalMark.all.fetchAll(db), by: \.transactionID).values.compactMap { Self.current($0) }
            return InvestmentUsage(payments: marks.filter { $0.investmentID == id }.count)
        }
    }

    /// Its typed values go with it; bank rows put into it count as spending again.
    public func deleteInvestment(_ id: String, at date: Date = Date()) throws {
        try database.write { db in
            for rows in Dictionary(grouping: try WithdrawalMark.all.fetchAll(db), by: \.transactionID).values {
                guard let current = Self.current(rows), current.investmentID == id else { continue }
                let m = WithdrawalMark(
                    id: UUID().uuidString, transactionID: current.transactionID, holdingID: nil,
                    replaces: Self.replacing(Self.heads(rows)), decidedAt: date)
                try WithdrawalMark.insert { m }.execute(db)
            }
            try InvestmentValue.where { $0.investmentID.eq(id) }.delete().execute(db)
            try Investment.find(id).delete().execute(db)
        }
    }

    @discardableResult
    public func addInvestment(
        name: String, kind: InvestmentKind, currency: String, amountMinor: Int, at date: Date = Date()
    ) throws -> Investment {
        let i = Investment(id: StableID.hash("investment\n\(UUID().uuidString)"), name: name, kind: kind.rawValue, currency: currency, createdAt: date)
        try database.write { db in
            try Investment.insert { i }.execute(db)
            try Self.insertValue(of: i.id, amountMinor: amountMinor, at: date, in: db)
        }
        return i
    }

    /// The current value as typed; it holds until the next one.
    public func recordInvestmentValue(of investmentID: String, amountMinor: Int, at date: Date = Date()) throws {
        try database.write { try Self.insertValue(of: investmentID, amountMinor: amountMinor, at: date, in: $0) }
    }

    public func investmentDetail(_ id: String, at date: Date = Date()) throws -> InvestmentDetail? {
        try database.read { db in
            guard let investment = try Investment.find(id).fetchOne(db) else { return nil }
            let values = try InvestmentValue.where { $0.investmentID.eq(id) }.order { $0.recordedAt.desc() }.fetchAll(db)
            let base = baseSnapshot(values.map { HoldingSnapshot(recordedAt: $0.recordedAt, amountMinor: $0.amountMinor) }, at: date)
            let payments = try Self.markedPayments(currency: investment.currency, in: db) { $0.investmentID == id }
                .sorted { $0.transaction.occurredAt > $1.transaction.occurredAt }
                .map { t, mark, minor in
                    InvestmentDetail.Payment(
                        id: t.id, description: t.description, occurredAt: t.occurredAt, minor: minor,
                        paidMinor: abs(t.amountMinor), paidCurrency: t.currency,
                        counts: HoldingMovement(occurredAt: t.occurredAt, amountMinor: 0, recordedAt: mark.decidedAt).counts(after: base, at: date))
                }
            return InvestmentDetail(
                investment: investment, valueMinor: try Self.value(of: id, at: date, in: db),
                history: values.map { .init(id: $0.id, minor: $0.amountMinor, recordedAt: $0.recordedAt) }, payments: payments)
        }
    }

    private static func insertValue(of investmentID: String, amountMinor: Int, at date: Date, in db: Database) throws {
        let v = InvestmentValue(
            id: StableID.hash("investmentValue\n\(UUID().uuidString)"), investmentID: investmentID, amountMinor: amountMinor, recordedAt: date)
        try InvestmentValue.insert { v }.execute(db)
    }

    static func value(of investmentID: String, at date: Date, in db: Database) throws -> Int {
        let snapshots = try InvestmentValue.where { $0.investmentID.eq(investmentID) }.fetchAll(db)
            .map { HoldingSnapshot(recordedAt: $0.recordedAt, amountMinor: $0.amountMinor) }
        guard let investment = try Investment.find(investmentID).fetchOne(db) else { return 0 }
        // Marking moves the money now, so a payment older than the typed value adds to it too; a value typed later replaces both.
        let added = try markedMovements(currency: investment.currency, countsFromMark: true, in: db) { $0.investmentID == investmentID }
        return holdingBalance(snapshots: snapshots, movements: added, at: date)
    }
}
