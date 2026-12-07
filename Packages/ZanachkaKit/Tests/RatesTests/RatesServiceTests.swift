import Domain
import Foundation
import Rates
import Store
import Testing

final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [String] = []
    func add(_ url: URL) { lock.withLock { urls.append(url.query() ?? "") } }
    var all: [String] { lock.withLock { urls } }
}

@Suite struct RatesServiceTests {
    func kyiv(_ text: String) -> Date { try! Date(text + "+02:00", strategy: .iso8601) }

    /// Answers with a USD row for the asked date, or [] for the dates in `unpublished`.
    func service(_ store: Store, _ requests: Requests, unpublished: Set<String> = [], defaults: UserDefaults = UserDefaults(suiteName: UUID().uuidString)!) -> RatesService {
        RatesService(store: store, defaults: defaults) { url in
            requests.add(url)
            let ymd = String(url.query()!.split(separator: "&")[0].dropFirst(5))
            if unpublished.contains(ymd) { return Data("[]".utf8) }
            let d = "\(ymd.suffix(2)).\(ymd.dropFirst(4).prefix(2)).\(ymd.prefix(4))"
            return Data(#"[{"r030":840,"txt":"Долар США","rate":41.5,"cc":"USD","exchangedate":"\#(d)"}]"#.utf8)
        }
    }

    @Test func dayRateIsFetchedOnceThenStored() async throws {
        let store = try Store.inMemory()
        let requests = Requests()
        let rates = service(store, requests, unpublished: ["20261203"])
        #expect(try await rates.rate("USD", on: "2026-09-03") == 41.5)
        #expect(try await rates.rate("USD", on: "2026-09-03") == 41.5)
        #expect(try await rates.rate("UAH", on: "2026-09-03") == 1)
        #expect(try await rates.rate("USD", on: "2026-12-03") == nil)
        #expect(requests.all == ["date=20260903&json", "date=20261203&json"])
    }

    @Test func morningLoadsTodayOnce() async throws {
        let store = try Store.inMemory()
        let requests = Requests()
        let rates = service(store, requests)
        try await rates.refresh(now: kyiv("2026-12-02T10:00:00"))
        try await rates.refresh(now: kyiv("2026-12-02T11:00:00"))
        #expect(requests.all == ["date=20261202&json"])
        #expect(try store.rate("USD", on: "2026-12-02") == 41.5)
    }

    @Test func afternoonAlsoAsksForTomorrow() async throws {
        let store = try Store.inMemory()
        let requests = Requests()
        try await service(store, requests).refresh(now: kyiv("2026-12-02T16:30:00"))
        #expect(requests.all == ["date=20261202&json", "date=20261203&json"])
        #expect(try store.hasRates(on: "2026-12-03"))
    }

    @Test func unpublishedTomorrowIsAskedAgainLater() async throws {
        let store = try Store.inMemory()
        let requests = Requests()
        let rates = service(store, requests, unpublished: ["20261203"])
        try await rates.refresh(now: kyiv("2026-12-02T16:10:00"))
        try await rates.refresh(now: kyiv("2026-12-02T17:00:00"))
        #expect(requests.all == ["date=20261202&json", "date=20261203&json", "date=20261203&json"])
        #expect(try !store.hasRates(on: "2026-12-03"))
    }

    @Test func loadsPastRatesForRowsInOtherCurrenciesOnce() async throws {
        let store = try Store.inMemory()
        try store.save(accounts: [Account(id: "usd", currency: "USD")])
        try store.save(transactions: [
            BankTransaction(id: "t", accountID: "usd", occurredAt: kyiv("2026-11-28T09:00:00"), description: "Shop", amountMinor: -1_000, currency: "USD")
        ])
        let requests = Requests()
        let rates = RatesService(store: store) { url in
            requests.add(url)
            guard url.path().hasSuffix("exchange_site") else {
                return Data(#"[{"rate":41.5,"cc":"USD","exchangedate":"02.12.2026"}]"#.utf8)
            }
            let days = ["28.11.2026", "29.11.2026", "30.11.2026", "01.12.2026"]
            return Data(("[" + days.map { #"{"rate":41,"rate_per_unit":41,"cc":"USD","exchangedate":"\#($0)"}"# }.joined(separator: ",") + "]").utf8)
        }
        try await rates.refresh(now: kyiv("2026-12-02T10:00:00"))
        try await rates.refresh(now: kyiv("2026-12-02T11:00:00"))
        #expect(requests.all == [
            "date=20261202&json", "start=20261128&end=20261201&valcode=usd&sort=exchangedate&order=desc&json",
        ])
        #expect(try store.monthOverview(MonthKey(year: 2026, month: 11), calendar: FX.kyiv).spentMinor == 41_000)
    }

    @Test func weekendUsesLastRateAndUSDTIsUSD() throws {
        let store = try Store.inMemory()
        try store.save(rates: [NBURate(date: "2026-12-04", currency: "USD", rate: 41.5)])
        #expect(try store.rate("USDT", on: "2026-12-06") == 41.5)
        #expect(try store.rate("USD", on: "2026-12-03") == nil)
    }

    @Test func savingsTotalConvertsAtNBURate() throws {
        let store = try Store.inMemory()
        let at = kyiv("2026-12-02T12:00:00")
        try store.save(rates: [NBURate(date: "2026-12-02", currency: "USD", rate: 41.5)])
        try store.addHolding(name: "Cash $", currency: "USD", amountMinor: 10_000, at: at)
        try store.addHolding(name: "Coins", currency: "BTC", amountMinor: 100, at: at)
        let o = try store.savingsOverview(at: at)
        #expect(o.totalMinor == 415_000)
        #expect(o.hasUncounted)
    }

    @Test func openingFetchesOnceBeforeAndOnceAfterFour() async throws {
        let store = try Store.inMemory()
        let requests = Requests()
        let rates = service(store, requests)
        try await rates.refresh(now: kyiv("2026-12-02T09:00:00"), onlyIfStale: true)
        let morning = requests.all.count
        try await rates.refresh(now: kyiv("2026-12-02T15:00:00"), onlyIfStale: true)
        #expect(requests.all.count == morning)
        try await rates.refresh(now: kyiv("2026-12-02T16:30:00"), onlyIfStale: true)
        #expect(requests.all.last == "date=20261203&json")
        let afternoon = requests.all.count
        try await rates.refresh(now: kyiv("2026-12-02T18:00:00"), onlyIfStale: true)
        #expect(requests.all.count == afternoon)
        #expect(rates.fetchedAt == kyiv("2026-12-02T16:30:00"))
    }

    @Test func openingRetriesHourlyWhileTomorrowIsUnpublished() async throws {
        let store = try Store.inMemory()
        let requests = Requests()
        let rates = service(store, requests, unpublished: ["20261203"])
        try await rates.refresh(now: kyiv("2026-12-02T16:30:00"), onlyIfStale: true)
        let first = requests.all.count
        try await rates.refresh(now: kyiv("2026-12-02T17:00:00"), onlyIfStale: true)
        #expect(requests.all.count == first)
        try await rates.refresh(now: kyiv("2026-12-02T17:31:00"), onlyIfStale: true)
        #expect(requests.all.last == "date=20261203&json")
    }

    @Test func noPriceRequestWithoutCoins() async throws {
        let store = try Store.inMemory()
        try store.addHolding(name: "Cash $", currency: "USD", amountMinor: 10_000, at: kyiv("2026-12-02T12:00:00"))
        try store.addHolding(name: "Tether", currency: "USDT", amountMinor: 100, at: kyiv("2026-12-02T12:00:00"))
        let requests = Requests()
        try await service(store, requests).refreshPrices()
        #expect(requests.all.isEmpty)
    }

    @Test func coinsCountInSavingsAtBinancePriceAndNBUDollar() async throws {
        let store = try Store.inMemory()
        let at = kyiv("2026-12-02T12:00:00")
        try store.save(rates: [NBURate(date: "2026-12-02", currency: "USD", rate: 41.5)])
        // 0.01 BTC and 0.5 ETH, in hundred-millionths.
        try store.addHolding(name: "Coins", currency: "BTC", amountMinor: 1_000_000, at: at)
        try store.addHolding(name: "Ether", currency: "ETH", amountMinor: 50_000_000, at: at)
        let requests = Requests()
        let rates = RatesService(store: store) { url in
            requests.add(url)
            return Data(#"[{"symbol":"BTCUSDT","price":"60000.00000000"},{"symbol":"ETHUSDT","price":"2000.00000000"}]"#.utf8)
        }
        try await rates.refreshPrices(now: at)
        #expect(requests.all == [#"symbols=%5B%22BTCUSDT%22,%22ETHUSDT%22%5D"#])
        let o = try store.savingsOverview(at: at)
        // (600 + 1000) USD at 41.5.
        #expect(o.totalMinor == 6_640_000)
        #expect(!o.hasUncounted)
        #expect(o.prices.map(\.id) == ["BTC", "ETH"])
        #expect(o.rates.map(\.currency) == ["USD"])
    }

    @Test func failedPriceFetchKeepsLastPrice() async throws {
        let store = try Store.inMemory()
        let at = kyiv("2026-12-02T12:00:00")
        try store.addHolding(name: "Coins", currency: "BTC", amountMinor: 100, at: at)
        try store.save(prices: [CryptoPrice(coin: "BTC", usdt: 60_000, fetchedAt: at)])
        let rates = RatesService(store: store) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: URLError.self) { try await rates.refreshPrices() }
        #expect(try store.cryptoPrices() == [CryptoPrice(coin: "BTC", usdt: 60_000, fetchedAt: at)])
    }

    @Test func pullAlwaysRuns() async throws {
        let store = try Store.inMemory()
        let requests = Requests()
        let rates = service(store, requests)
        try await rates.refresh(now: kyiv("2026-12-02T10:00:00"), onlyIfStale: true)
        try await rates.refresh(now: kyiv("2026-12-02T10:05:00"))
        #expect(rates.fetchedAt == kyiv("2026-12-02T10:05:00"))
    }
}
