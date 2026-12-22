import Domain
import Foundation
import Observation
import Store

@MainActor @Observable
public final class SavingsModel {
    public private(set) var overview: SavingsOverview?
    /// The last change the user made could not be saved.
    public private(set) var saveFailed = false
    @ObservationIgnored let store: Store
    @ObservationIgnored private var showsInvestments = true
    /// When NBU rates were last fetched on this device; nil before the first fetch.
    public private(set) var ratesFetchedAt: Date?
    public typealias RefreshRates = @Sendable (_ onlyIfStale: Bool) async -> Date?
    @ObservationIgnored let refreshRates: RefreshRates?
    /// Stable ids of the monobank cards the user chose; nil means all.
    @ObservationIgnored let chosenCards: @Sendable () -> Set<String>?

    public init(store: Store, refreshRates: RefreshRates? = nil, chosenCards: @escaping @Sendable () -> Set<String>? = { nil }) {
        self.store = store
        self.refreshRates = refreshRates
        self.chosenCards = chosenCards
    }

    /// Shows what is stored, then again with fresh NBU rates. Opening passes `onlyIfStale`; a pull always fetches.
    public func refresh(onlyIfStale: Bool = false) async {
        await reload()
        guard let refreshRates else { return }
        let fetched = await refreshRates(onlyIfStale)
        if ratesFetchedAt != fetched { ratesFetchedAt = fetched }
        await reload()
    }

    /// Reloads when the database changes, including rows iCloud brings in; ends with the view.
    func followChanges() async {
        do {
            for try await _ in store.changes().dropFirst() { await reload() }
        } catch {}
    }

    public func reload() async {
        let (cards, investments) = (chosenCards(), showsInvestments)
        let result = try? await store.perform { try $0.savingsOverview(cards: cards, investments: investments) }
        if let result, overview != result { overview = result }
    }

    /// Hidden investments leave the total too.
    public func showInvestments(_ shown: Bool) async {
        guard showsInvestments != shown else { return }
        showsInvestments = shown
        await reload()
    }

    @discardableResult
    private func write(_ work: @escaping @Sendable (Store) throws -> Void) async -> Bool {
        do {
            try await store.perform(work)
            saveFailed = false
            await reload()
            return true
        } catch {
            saveFailed = true
            return false
        }
    }

    func addHolding(name: String, currency: String, amountMinor: Int, kind: String = "cash", creditLimitMinor: Int = 0) async -> Bool {
        await write { _ = try $0.addHolding(name: name, currency: currency, amountMinor: amountMinor, kind: kind, creditLimitMinor: creditLimitMinor) }
    }

    func setCreditLimit(_ id: String, minor: Int) async -> Bool {
        await write { try $0.setCreditLimit(id, minor: minor) }
    }

    func detail(_ id: String) async -> HoldingDetail? {
        (try? await store.perform { try $0.holdingDetail(id) }) ?? nil
    }

    func recordValue(of id: String, amountMinor: Int) async -> Bool {
        await write { try $0.recordValue(of: id, amountMinor: amountMinor) }
    }

    func holdingUsage(_ id: String) async -> Store.HoldingUsage? {
        try? await store.perform { try $0.holdingUsage(id) }
    }

    func renameHolding(_ id: String, to name: String) async -> Bool {
        await write { try $0.renameHolding(id, to: name) }
    }

    func deleteHolding(_ id: String) async -> Bool {
        await write { try $0.deleteHolding(id) }
    }

    func renameInvestment(_ id: String, to name: String) async -> Bool {
        await write { try $0.renameInvestment(id, to: name) }
    }

    func investmentUsage(_ id: String) async -> Store.InvestmentUsage? {
        try? await store.perform { try $0.investmentUsage(id) }
    }

    func deleteInvestment(_ id: String) async -> Bool {
        await write { try $0.deleteInvestment(id) }
    }

    func addInvestment(name: String, kind: InvestmentKind, currency: String, amountMinor: Int) async -> Bool {
        await write { _ = try $0.addInvestment(name: name, kind: kind, currency: currency, amountMinor: amountMinor) }
    }

    func investmentDetail(_ id: String) async -> InvestmentDetail? {
        (try? await store.perform { try $0.investmentDetail(id) }) ?? nil
    }

    func recordInvestmentValue(of id: String, amountMinor: Int) async -> Bool {
        await write { try $0.recordInvestmentValue(of: id, amountMinor: amountMinor) }
    }
}

/// Currencies and coins offered for a card.
let holdingCurrencies = Money.holdingCurrencies
/// Coins live in Crypto, so investments are in money only.
let investmentCurrencies = DisplayCurrency.allCases.map(\.rawValue)
