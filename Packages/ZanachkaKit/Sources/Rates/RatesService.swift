import Domain
import Foundation
import Store

/// Keeps NBU rates current: today's if missing, and tomorrow's once NBU publishes them in the afternoon.
public struct RatesService: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    let store: Store
    let fetch: Fetch
    // UserDefaults is thread-safe but not marked Sendable.
    nonisolated(unsafe) let defaults: UserDefaults
    static let fetchedKey = "zanachka.ratesFetchedAt"

    /// No disk cache: the answers name the currencies and coins the user holds.
    public static let session = URLSession(configuration: .ephemeral)

    public init(store: Store, defaults: UserDefaults = .standard, fetch: @escaping Fetch = { try await RatesService.session.data(from: $0).0 }) {
        self.store = store
        self.defaults = defaults
        self.fetch = fetch
    }

    /// When rates were last fetched on this device; local only.
    public var fetchedAt: Date? {
        (defaults.object(forKey: Self.fetchedKey) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// Runs on pull to refresh and after a bank sync; at most one request per missing Kyiv date.
    /// `onlyIfStale` (Savings opening) fetches at most once before and once after 16:00 Kyiv.
    public func refresh(now: Date = Date(), onlyIfStale: Bool = false) async throws {
        if onlyIfStale, try !isStale(now) { return }
        let today = FX.nbuDate(now)
        if try !store.hasRates(on: today) { try await load(today) }
        // NBU sets the next day's rate in the afternoon; an empty answer means not yet.
        let hour = FX.kyiv.component(.hour, from: now)
        let tomorrow = FX.nbuDate(now.addingTimeInterval(86_400))
        if hour >= 16, try !store.hasRates(on: tomorrow) { try await load(tomorrow) }
        try await loadHistory(today: today)
        defaults.set(now.timeIntervalSince1970, forKey: Self.fetchedKey)
    }

    /// Stale when the last fetch was before the latest boundary, 00:00 or 16:00 Kyiv. After 16:00, while NBU
    /// has not published tomorrow's rates, it is tried again at most once an hour.
    func isStale(_ now: Date) throws -> Bool {
        guard let last = fetchedAt else { return true }
        let afternoon = FX.kyiv.date(bySettingHour: 16, minute: 0, second: 0, of: now)!
        let boundary = now >= afternoon ? afternoon : FX.kyiv.startOfDay(for: now)
        if last < boundary { return true }
        let tomorrow = FX.nbuDate(now.addingTimeInterval(86_400))
        guard now >= afternoon, now.timeIntervalSince(last) >= 3600 else { return false }
        return try !store.hasRates(on: tomorrow)
    }

    /// Fills every Kyiv date from the oldest row in a currency to today: at most one request per currency with a gap.
    func loadHistory(today: String) async throws {
        for (currency, oldest) in try store.currenciesNeedingRates().sorted(by: { $0.key < $1.key }) {
            let from = min(FX.nbuDate(oldest), today)
            let have = try store.rateDates(currency, from: from, to: today)
            let missing = FX.dates(from: from, to: today).filter { !have.contains($0) }
            guard let first = missing.first, let last = missing.last else { continue }
            let rows = try JSONDecoder().decode([Row].self, from: try await fetch(Self.rangeURL(currency, from: first, to: last)))
            try store.save(rates: rows.compactMap { r in
                guard let date = r.isoDate, r.perUnit > 0 else { return nil }
                return NBURate(date: date, currency: currency, rate: r.perUnit)
            })
        }
    }

    /// The NBU rate of one day: stored, else one request for that date; nil until NBU publishes it.
    public func rate(_ currency: String, on day: String) async throws -> Double? {
        if currency == "UAH" { return 1 }
        if try store.rateDates(currency, from: day, to: day).contains(day) { return try store.rate(currency, on: day) }
        let rows = try JSONDecoder().decode([Row].self, from: try await fetch(Self.url(day)))
        try store.save(rates: rows.filter { $0.rate > 0 }.map { NBURate(date: $0.isoDate ?? day, currency: $0.cc, rate: $0.rate) })
        return rows.first { $0.cc == currency && $0.rate > 0 }?.rate
    }

    func load(_ date: String) async throws {
        let rows = try JSONDecoder().decode([Row].self, from: try await fetch(Self.url(date)))
        // Stored under the date NBU answers with, in case it returns an older day's rate.
        try store.save(rates: rows.filter { $0.rate > 0 }.map { NBURate(date: $0.isoDate ?? date, currency: $0.cc, rate: $0.rate) })
    }

    /// Binance prices of the coins holdings are in, one request; on every Savings open and pull, never polled.
    /// A failed fetch keeps the last prices.
    public func refreshPrices(now: Date = Date()) async throws {
        let coins = try store.coinsNeedingPrices()
        guard !coins.isEmpty else { return }
        let rows = try JSONDecoder().decode([Ticker].self, from: try await fetch(Self.pricesURL(coins)))
        try store.save(prices: rows.compactMap { t in
            guard t.symbol.hasSuffix("USDT"), let price = Double(t.price), price > 0 else { return nil }
            return CryptoPrice(coin: String(t.symbol.dropLast(4)), usdt: price, fetchedAt: now)
        })
    }

    /// Binance's market-data-only host; checked on 2026-12-02 with BTCUSDT and ETHUSDT.
    static func pricesURL(_ coins: [String]) -> URL {
        let symbols = "[" + coins.map { #""\#($0)USDT""# }.joined(separator: ",") + "]"
        var url = URLComponents(string: "https://data-api.binance.vision/api/v3/ticker/price")!
        url.queryItems = [URLQueryItem(name: "symbols", value: symbols)]
        return url.url!
    }

    struct Ticker: Decodable {
        var symbol: String
        var price: String
    }

    /// One currency over a date range; checked against bank.gov.ua on 2026-12-02.
    static func rangeURL(_ currency: String, from: String, to: String) -> URL {
        let ymd = { (d: String) in d.replacing("-", with: "") }
        return URL(string: "https://bank.gov.ua/NBU_Exchange/exchange_site?start=\(ymd(from))&end=\(ymd(to))&valcode=\(currency.lowercased())&sort=exchangedate&order=desc&json")!
    }

    static func url(_ date: String) -> URL {
        URL(string: "https://bank.gov.ua/NBUStatService/v1/statdirectory/exchange?date=\(date.replacing("-", with: ""))&json")!
    }

    struct Row: Decodable {
        var cc: String
        var rate: Double
        /// The range endpoint quotes some currencies per 10 or 100 units in `rate`.
        var rate_per_unit: Double?
        /// dd.MM.yyyy
        var exchangedate: String?

        var perUnit: Double { rate_per_unit ?? rate }

        var isoDate: String? {
            let parts = exchangedate?.split(separator: ".") ?? []
            return parts.count == 3 ? "\(parts[2])-\(parts[1])-\(parts[0])" : nil
        }
    }
}
