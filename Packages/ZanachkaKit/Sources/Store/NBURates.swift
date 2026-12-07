import Domain
import Foundation
import SQLiteData

/// Local only: NBU hryvnia rate of one currency on one Kyiv date. Each device fetches its own.
@Table
public struct NBURate: Identifiable, Sendable, Equatable {
    public let id: String
    /// YYYY-MM-DD, Kyiv.
    public var date = ""
    public var currency = ""
    /// Hryvnias per one unit.
    public var rate = 0.0

    public init(date: String, currency: String, rate: Double) {
        self.id = FX.rateKey(date: date, currency: currency)
        self.date = date
        self.currency = currency
        self.rate = rate
    }
}

extension Store {
    public func save(rates: [NBURate]) throws {
        try database.write { db in
            for r in rates { try NBURate.upsert { r }.execute(db) }
        }
    }

    public func hasRates(on date: String) throws -> Bool {
        try database.read { try NBURate.where { $0.date.eq(date) }.fetchCount($0) } > 0
    }

    /// The rate row in effect on `date`, with the date NBU set it for.
    public func latestRate(_ currency: String, onOrBefore date: String) throws -> NBURate? {
        try database.read { db in
            try NBURate.where { $0.currency.eq(currency) && $0.date.lte(date) }.order { $0.date.desc() }.limit(1).fetchOne(db)
        }
    }

    /// The latest rate on or before `date`; weekends and holidays keep the last one.
    public func rate(_ currency: String, on date: String) throws -> Double? {
        try database.read { try Self.rate(currency, on: date, in: $0) }
    }

    static func rate(_ currency: String, on date: String, in db: Database) throws -> Double? {
        // Coins use the latest Binance price, at the NBU dollar rate of `date`.
        if pricedCoins.contains(currency) {
            guard let usdt = try CryptoPrice.find(currency).fetchOne(db)?.usdt, let usd = try rate("USD", on: date, in: db) else { return nil }
            return usdt * usd
        }
        let code = FX.nbuCurrency(currency)
        return try NBURate.where { $0.currency.eq(code) && $0.date.lte(date) }
            .order { $0.date.desc() }
            .fetchOne(db)?.rate
    }

    /// Kyiv dates in [from, to] that have a stored rate for `currency`.
    public func rateDates(_ currency: String, from: String, to: String) throws -> Set<String> {
        try database.read { db in
            Set(try NBURate.where { $0.currency.eq(currency) && $0.date.gte(from) && $0.date.lte(to) }.fetchAll(db).map(\.date))
        }
    }

    /// NBU currencies that rows or holdings are in, with the earliest date a rate is needed for.
    public func currenciesNeedingRates() throws -> [String: Date] {
        let rows = try classifiedRows()
        var oldest: [String: Date] = [:]
        let note = { (currency: String, date: Date) in
            let c = FX.nbuCurrency(currency)
            if c != "UAH", !Money.coins.contains(c) { oldest[c] = min(oldest[c] ?? date, date) }
        }
        for r in rows { note(r.currency, r.occurredAt) }
        // A withdrawal into a holding of a third currency is converted on the bank row's date.
        if let first = rows.map(\.occurredAt).min() {
            for h in try holdings() { note(h.currency, first) }
        }
        return oldest
    }

    /// Minor units in hryvnias, or nil without a rate (e.g. a coin before its first price).
    public func uahMinor(_ minor: Int, currency: String, at date: Date = Date()) throws -> Int? {
        try database.read { db in
            FX.convert(minor, from: currency, to: "UAH") { c in (try? Self.rate(c, on: FX.nbuDate(date), in: db)) ?? nil }
        }
    }
}

/// Every stored rate, for converting many rows at once.
struct RateBook: Sendable {
    private var byCurrency: [String: [(date: String, rate: Double)]] = [:]

    init(_ rates: [NBURate]) {
        for r in rates { byCurrency[r.currency, default: []].append((r.date, r.rate)) }
        for key in byCurrency.keys { byCurrency[key]!.sort { $0.date < $1.date } }
    }

    func rate(_ currency: String, on date: String) -> Double? {
        guard let list = byCurrency[FX.nbuCurrency(currency)] else { return nil }
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if list[mid].date <= date { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? list[lo - 1].rate : nil
    }

    func uah(_ minor: Int, _ currency: String, at date: Date) -> Int? {
        let day = FX.nbuDate(date)
        return FX.convert(minor, from: currency, to: "UAH") { rate($0, on: day) }
    }
}
