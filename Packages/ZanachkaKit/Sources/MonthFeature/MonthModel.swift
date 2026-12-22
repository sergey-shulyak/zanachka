import DesignSystem
import Domain
import Foundation
import Intelligence
import Observation
import Store
import Synchronization

/// Hears about a bank sync, for the Live Activity and background finish; `cancel` stops the sync.
@MainActor public protocol SyncReporter: AnyObject {
    func syncStarted(cancel: @escaping @MainActor () -> Void)
    func syncProgressed(_ progress: SyncProgress)
    func syncEnded(success: Bool)
}

/// A month's rosette and total, drawn as its page in the header.
public struct MonthPage: Sendable, Equatable {
    public let rosette: RosetteGeometry
    public let spentMinor: Int
}

extension MonthPage {
    init(categories: [MonthOverview.CategoryTotal], spentMinor: Int, incomeMinor: Int) {
        rosette = RosetteGeometry(
            categories: categories.map { ($0.key, $0.spentMinor, $0.previousMinor) }, spentMinor: spentMinor, incomeMinor: incomeMinor,
            comparedRange: categories.first?.comparedRange)
        self.spentMinor = spentMinor
    }
}

/// A saved "Always put X in Y" and the rule it replaced, kept so the receipt can undo it.
struct RuleChange: Sendable, Equatable {
    let saved: CategoryRule
    let replaced: CategoryRule?
}

@MainActor @Observable
public final class MonthModel: SyncSource {
    public typealias Progress = @Sendable (SyncProgress) -> Void
    public typealias Sync = @Sendable (@escaping Progress) async throws -> Void
    /// True when the bank had something older to give.
    public typealias LoadOlder = @Sendable (@escaping Progress) async throws -> Bool

    public private(set) var month: MonthKey
    public private(set) var overview: MonthOverview?
    public private(set) var rosette = RosetteGeometry(categories: [])
    public private(set) var syncFailed = false
    /// The last change the user made could not be saved.
    public private(set) var saveFailed = false
    /// Set while a bank sync runs.
    public private(set) var syncProgress: SyncProgress?
    /// When any account last reached the bank; nil before the first sync.
    public private(set) var lastSynced: Date?
    /// False when this device has no bank token: no syncs, pulls or stale prompts. nil until checked, which allows them.
    public private(set) var hasBank: Bool?
    /// Payments the bank dropped after the user decided on them; each waits for Remove or Keep.
    public private(set) var vanished: [VanishedPayment] = []
    /// Decisions two devices made offline; each waits for the user to pick one.
    public private(set) var conflicts: [DecisionConflict] = []
    /// Apple Intelligence picks for review cards, by row id; shown for the user to confirm, kept on this device only.
    public private(set) var suggestions: [String: Suggestion] = [:]
    /// Apple Intelligence headline and highlights for the recap bullets; nil shows the bullets alone.
    public private(set) var recapNotes: RecapNotes?
    /// Set while the model writes the recap; the last notes stay until the new ones are ready.
    public private(set) var summarizingMonth: MonthKey?
    public var summarizing: Bool { summarizingMonth == month }
    /// The manual entry sheet; also opened by the Control Center button once the app is unlocked.
    public var entering = false
    /// Months with rows, newest first, for the title menu.
    public private(set) var months: [MonthKey] = []
    /// The shown month and up to two on each side, built off the main actor so a swipe shows them at once.
    public private(set) var pages: [MonthKey: MonthPage] = [:]
    /// Hryvnias per dollar and per euro for each shown month, at its display date; only what is stored.
    public private(set) var displayRates: [MonthKey: [String: Double]] = [:]
    /// Counts finished syncs, so the view plays its haptic once per sync.
    public private(set) var syncsSucceeded = 0
    /// Counts saved manual entries, for the success haptic.
    public private(set) var entriesSaved = 0
    /// Review's actions on this month, latest last; each can be taken back, with no time limit.
    public private(set) var reviewed: [Reviewed] = []

    public enum Reviewed: Equatable, Sendable {
        case sorted(CategoryDecision, key: String)
        case later(rowID: String, previous: Date?)
    }

    @ObservationIgnored let store: Store
    @ObservationIgnored let sync: Sync?
    /// Older months, from a pull on the empty month before the oldest; runs like a pull, one sync at a time.
    @ObservationIgnored let loadOlder: LoadOlder?
    /// The bank gave nothing older: no more empty months to pull on. Kept by the host across launches.
    public private(set) var nothingOlder: Bool
    @ObservationIgnored public var nothingOlderChanged: (@MainActor (Bool) -> Void)?
    public typealias RefreshRates = @Sendable (_ onlyIfStale: Bool) async -> Void
    @ObservationIgnored let refreshRates: RefreshRates?
    /// Fetches the NBU rates of one Kyiv date (currency, YYYY-MM-DD) into the store; a no-op when stored.
    public typealias LoadRate = @Sendable (_ currency: String, _ day: String) async -> Void
    @ObservationIgnored let loadRate: LoadRate?
    @ObservationIgnored let calendar: Calendar
    /// Owned by the model, so leaving the tab or ending a pull never cancels a sync.
    @ObservationIgnored private var syncTask: Task<Bool, Never>?
    @ObservationIgnored public weak var reporter: (any SyncReporter)?
    /// Runs once a sync ended and the month reloaded, and without a bank whenever the month changed: refreshes the widget snapshot.
    @ObservationIgnored public var synced: (@MainActor () async -> Void)?
    /// nil while the user has Apple Intelligence off or the device can't run it.
    @ObservationIgnored private var intelligence: Intelligence?
    @ObservationIgnored private var thinking: Task<Void, Never>?
    /// `think()` was called while a pass ran: new rows may have arrived.
    @ObservationIgnored private var thinkAgain = false
    /// Notes per month with the bullets they were written for; kept until Apple Intelligence is turned off.
    @ObservationIgnored private var notes: [MonthKey: (recap: [RecapItem], notes: RecapNotes?)] = [:]
    @ObservationIgnored private var summary: Task<Void, Never>?

    public init(
        store: Store, sync: Sync? = nil, loadOlder: LoadOlder? = nil, nothingOlder: Bool = false, refreshRates: RefreshRates? = nil, loadRate: LoadRate? = nil,
        intelligence: Intelligence? = nil,
        now: Date = Date(), calendar: Calendar = .current
    ) {
        self.store = store
        self.sync = sync
        self.loadOlder = loadOlder
        self.nothingOlder = nothingOlder
        self.refreshRates = refreshRates
        self.loadRate = loadRate
        self.intelligence = intelligence
        self.hasIntelligence = intelligence != nil
        self.calendar = calendar
        self.month = MonthKey(now, calendar: calendar)
    }

    var currentMonth: MonthKey { MonthKey(Date(), calendar: calendar) }

    /// The header's months, oldest first: from the oldest with rows, or the shown one, to this month.
    var pageMonths: [MonthKey] {
        let newest = max(currentMonth, month, months.first ?? month)
        // One empty month before the oldest, to pull on for older payments.
        let older = pullsOlder && !months.isEmpty ? months.last?.shifted(-1) : nil
        var m = min(older ?? months.last ?? month, month)
        var all: [MonthKey] = []
        while m <= newest {
            all.append(m)
            m = m.shifted(1)
        }
        return all
    }

    var canLoadOlder: Bool { loadOlder != nil && hasBank != false }
    private var pullsOlder: Bool { canLoadOlder && !nothingOlder }

    /// The shown month lies before the oldest with payments: a pull there loads it from the bank.
    var showsOlderMonth: Bool { months.last.map { month < $0 } ?? false }
    var pullLoadsOlder: Bool { showsOlderMonth && pullsOlder }

    /// Set from the Keychain on open and when the bank is connected or removed in Settings.
    public func setBank(_ connected: Bool) {
        guard hasBank != connected else { return }
        // A newly connected bank may reach further back than the last one.
        if connected, hasBank == false, nothingOlder { setNothingOlder(false) }
        hasBank = connected
        // Without syncs the widgets follow typed entries instead.
        if !connected { Task { await synced?() } }
    }

    /// Reads and computes off the main actor; the view only gets finished values.
    public func reload() async {
        let (store, month, calendar) = (store, month, calendar)
        let newest = max(currentMonth, month)
        let beside = (-2...2).map(month.shifted).filter { $0 != month && $0 <= newest }
        let result = try? await store.perform { store -> (MonthOverview, [MonthKey: MonthPage]) in
            let o = try store.monthOverview(month, calendar: calendar)
            var pages = [month: MonthPage(categories: o.categories, spentMinor: o.spentMinor, incomeMinor: o.incomeMinor)]
            for f in try store.monthFaces(beside, calendar: calendar) {
                pages[f.month] = MonthPage(categories: f.categories, spentMinor: f.spentMinor, incomeMinor: f.incomeMinor)
            }
            return (o, pages)
        }
        if let categories = try? await store.perform({ try $0.customCategories().map(\.info) }) {
            CustomCategories.shared.update(categories)
        }
        let synced = (try? await store.perform { try $0.lastSynced() }) ?? nil
        if lastSynced != synced { lastSynced = synced }
        if let months = try? await store.perform({ try $0.monthsWithData(calendar: calendar) }), self.months != months {
            self.months = months
        }
        if let attention = try? await store.perform({ (try $0.vanishedPayments(), try $0.decisionConflicts()) }) {
            if vanished != attention.0 { vanished = attention.0 }
            if conflicts != attention.1 { conflicts = attention.1 }
        }
        guard let result, month == self.month else { return }
        if overview != result.0 {
            overview = result.0
            if hasBank == false { Task { await self.synced?() } }
        }
        if let shown = result.1[month], rosette != shown.rosette { rosette = shown.rosette }
        if pages != result.1 { pages = result.1 }
        await loadDisplayRates()
        think()
    }

    /// The rate the shown figures of `month` convert at; nil shows hryvnias.
    func rate(_ currency: DisplayCurrency, for month: MonthKey) -> Double? {
        currency == .uah ? 1 : displayRates[month]?[currency.rawValue]
    }

    /// Reads one stored rate per page and currency; the sums are never recomputed.
    func loadDisplayRates() async {
        let (store, calendar) = (store, calendar)
        let months = Array(pages.keys)
        let rates = try? await store.perform { store in
            Dictionary(uniqueKeysWithValues: months.map { month -> (MonthKey, [String: Double]) in
                let day = DisplayCurrency.rateDay(month, calendar: calendar)
                return (month, Dictionary(uniqueKeysWithValues: DisplayCurrency.allCases.dropFirst().map(\.rawValue).compactMap { c in ((try? store.rate(c, on: day)) ?? nil).map { (c, $0) } }))
            })
        }
        if let rates, rates != displayRates { displayRates = rates }
    }

    /// For the chosen currency, fetches the rate of each page's day that is not stored: one request per missing month end
    /// (NBU answers every currency at once), none for months without spending.
    public func loadRates(for currency: DisplayCurrency) async {
        guard currency != .uah, let loadRate else { return }
        var fetched = false
        let current = MonthKey(Date(), calendar: calendar)
        for (month, page) in pages where page.spentMinor > 0 {
            let day = DisplayCurrency.rateDay(month, calendar: calendar)
            // The daily refresh keeps the current month fresh; a past month needs its own last day, not an older rate.
            if month == current {
                guard rate(currency, for: month) == nil else { continue }
            } else {
                let stored = try? await store.perform { try $0.rateDates(currency.rawValue, from: day, to: day).contains(day) }
                guard stored != true else { continue }
            }
            await loadRate(currency.rawValue, day)
            fetched = true
        }
        if fetched { await loadDisplayRates() }
    }

    public private(set) var hasIntelligence = false

    /// Turning it off drops everything the model proposed.
    public func useIntelligence(_ intelligence: Intelligence?) {
        thinking?.cancel()
        thinking = nil
        self.intelligence = intelligence
        hasIntelligence = intelligence != nil
        thinkAgain = false
        summary?.cancel()
        summary = nil
        summarizingMonth = nil
        notes = [:]
        if !suggestions.isEmpty { suggestions = [:] }
        if recapNotes != nil { recapNotes = nil }
        if intelligence == nil {
            let store = store
            Task { try? await store.perform { try $0.clearSuggestions() } }
        }
        think()
    }

    /// Asks the model once per merchant of every open review row in any month that has no stored answer yet,
    /// so after a sync, not on launch; never while a sync runs. The recap waits for `summarize()`.
    private func think() {
        guard let intelligence, syncProgress == nil else { return }
        guard thinking == nil else { thinkAgain = true; return }
        thinking = Task {
            let store = store
            guard let work = try? await store.perform({ s in
                (try s.merchantsToSuggest(), try s.aiSuggestions(), try s.recentChoices(), try s.customCategories().map(\.info))
            }) else { thinking = nil; return }
            let (merchants, stored, examples, custom) = work
            var byRow = Dictionary(stored.map { ($0.transactionID, $0) }, uniquingKeysWith: { a, _ in a })
            show(byRow)
            for merchant in merchants {
                let missing = merchant.rowIDs.filter { byRow[$0] == nil }
                guard !missing.isEmpty else { continue }
                let answer: (key: String?, withdrawal: Bool)
                // A new row from a merchant already asked about takes the same answer.
                if let known = merchant.rowIDs.lazy.compactMap({ byRow[$0] }).first {
                    answer = (known.categoryKey, known.isWithdrawal)
                } else {
                    let suggestion = await intelligence.suggest(
                        description: merchant.description, mcc: merchant.mcc, examples: examples, custom: custom)
                    if Task.isCancelled { return }
                    switch suggestion {
                    case .category(let key)?: answer = (key, false)
                    case .withdrawal?: answer = (nil, true)
                    case nil: answer = (nil, false)
                    }
                }
                let new = missing.map { AISuggestion(transactionID: $0, categoryKey: answer.key, isWithdrawal: answer.withdrawal) }
                try? await store.perform { try $0.saveSuggestions(new) }
                if Task.isCancelled { return }
                for s in new { byRow[s.transactionID] = s }
                show(byRow)
            }
            thinking = nil
            if thinkAgain {
                thinkAgain = false
                think()
            }
        }
    }

    private func show(_ stored: [String: AISuggestion]) {
        let shown = stored.compactMapValues { s -> Suggestion? in
            s.isWithdrawal ? .withdrawal : s.categoryKey.map { .category($0) }
        }
        if suggestions != shown { suggestions = shown }
    }

    /// Writes the recap for the shown month, from a tap or a sync that changed the bullets.
    public func summarize() {
        guard let intelligence, let overview, overview.month == month, summary == nil else { return }
        summarizingMonth = overview.month
        summary = Task {
            let written = await intelligence.recap(overview.recap, locale: .current, custom: CustomCategories.shared.all)
            if Task.isCancelled { return }
            notes[overview.month] = (overview.recap, written)
            if overview.month == month { recapNotes = written }
            summarizingMonth = nil
            summary = nil
        }
    }

    /// Synced more than 2 days ago: Month asks the user to pull, since a full sync takes minutes.
    public var isStale: Bool {
        guard hasBank != false else { return false }
        return lastSynced.map { Date().timeIntervalSince($0) > 48 * 3600 } ?? false
    }

    /// Without `force` (on open), only the very first sync runs; later ones start from pull to refresh.
    /// `waitForSync: false` returns once the sync started, so a pull ends and the status row shows progress.
    public func refresh(force: Bool = true, waitForSync: Bool = true) async {
        await reload()
        if let refreshRates {
            // On every return to the app: only when NBU may have published since the last fetch.
            await refreshRates(true)
            await reload()
        }
        if let syncTask {
            if waitForSync { _ = await syncTask.value }
            return
        }
        guard let sync, hasBank != false else { return }
        if !force, lastSynced != nil { return }
        let task = Task { await runSync(sync) }
        syncTask = task
        if waitForSync { _ = await task.value }
    }

    /// A pull: returns once the sync started, so the pull ends and the status row shows progress.
    public func pullToSync() async {
        if pullLoadsOlder {
            // The empty month before the oldest asks for that month from the bank instead.
            Task { _ = await loadOlderMonths() }
            await Task.yield()
            return
        }
        await refresh(waitForSync: false)
    }

    /// Waits for a running sync, so only one talks to the bank; then shows progress and may finish in the background
    /// like a pull. False when it failed.
    public func loadOlderMonths() async -> Bool {
        guard let loadOlder, hasBank != false else { return false }
        while let running = syncTask { _ = await running.value }
        let found = Mutex(false)
        let task = Task { await runSync { progress in
            let any = try await loadOlder(progress)
            found.withLock { $0 = any }
        } }
        syncTask = task
        let succeeded = await task.value
        if succeeded, !found.withLock({ $0 }) { setNothingOlder(true) }
        return succeeded
    }

    private func setNothingOlder(_ value: Bool) {
        nothingOlder = value
        nothingOlderChanged?(value)
    }

    @discardableResult
    private func runSync(_ sync: Sync) async -> Bool {
        syncProgress = SyncProgress(stage: .starting)
        // Every sync follows a user action: connecting the bank, or a pull.
        reporter?.syncStarted { [weak self] in self?.syncTask?.cancel() }
        var success = false
        do {
            try await sync { [weak model = self] progress in
                Task { @MainActor in
                    // A late update must not bring back the row after the sync ended.
                    guard let model, model.syncProgress != nil else { return }
                    var next = progress
                    if let old = model.syncProgress, old.overallDone == next.overallDone { next.stepStart = old.stepStart }
                    model.syncProgress = next
                    // New rows arrive through `followChanges`; reloading here too doubled the work per step.
                    model.reporter?.syncProgressed(progress)
                }
            }
            syncFailed = false
            success = true
            syncsSucceeded += 1
        } catch {
            syncFailed = !Task.isCancelled
        }
        syncProgress = nil
        reporter?.syncEnded(success: success)
        syncTask = nil
        // New rows may be in currencies whose rates are not loaded yet.
        await refreshRates?(false)
        await reload()
        // Only new bullets earn new words, and only where the user already asked for them.
        if success, let overview, let noted = notes[overview.month], noted.recap != overview.recap { summarize() }
        await synced?()
        return success
    }

    /// Reloads when the database changes, including rows iCloud brings in; ends with the view.
    func followChanges() async {
        do {
            for try await _ in store.changes().dropFirst() { await reload() }
        } catch {}
    }

    func show(_ month: MonthKey) async {
        self.month = month
        if let page = pages[month], rosette != page.rosette { rosette = page.rosette }
        reviewed = []
        let kept = notes[month]?.notes
        if recapNotes != kept { recapNotes = kept }
        await reload()
    }

    func categoryDetail(_ key: String) async -> CategoryDetail? {
        let (store, month, calendar) = (store, month, calendar)
        return try? await store.perform { try $0.categoryDetail(key, month: month, calendar: calendar) }
    }

    func holdings() async -> [Holding] {
        (try? await store.perform { try $0.holdings() }) ?? []
    }

    func lastManualEntry() async -> ManualEntry? {
        (try? await store.perform { try $0.lastManualEntry() }) ?? nil
    }

    func lastManualEntry(kind: String) async -> ManualEntry? {
        (try? await store.perform { try $0.lastManualEntry(kind: kind) }) ?? nil
    }

    /// Added from the purchase sheet; nil when the database refused it.
    func addHolding(name: String, currency: String, amountMinor: Int, kind: String = "cash", creditLimitMinor: Int = 0) async -> Holding? {
        try? await store.perform { try $0.addHolding(name: name, currency: currency, amountMinor: amountMinor, kind: kind, creditLimitMinor: creditLimitMinor) }
    }

    /// Saves, then reloads; false when the database refused the change.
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

    func addManualEntry(
        from holdingID: String, description: String, amountMinor: Int, categoryKey: String?, kind: String = "expense",
        to toHoldingID: String? = nil, at date: Date
    ) async -> Bool {
        let saved = await write {
            _ = try $0.addManualEntry(
                from: holdingID, description: description, amountMinor: amountMinor, categoryKey: categoryKey, kind: kind,
                to: toHoldingID, at: date)
        }
        if saved { await entrySaved() }
        return saved
    }

    func updateManualEntry(
        _ id: String, from holdingID: String, description: String, amountMinor: Int, categoryKey: String?, kind: String = "expense",
        to toHoldingID: String? = nil, at date: Date
    ) async -> Bool {
        let saved = await write {
            try $0.updateManualEntry(
                id, from: holdingID, description: description, amountMinor: amountMinor, categoryKey: categoryKey, kind: kind,
                to: toHoldingID, at: date)
        }
        if saved { await entrySaved() }
        return saved
    }

    func deleteManualEntry(_ id: String) async {
        if await write({ try $0.deleteManualEntry(id) }) { await refreshWidgets() }
    }

    private func entrySaved() async {
        entriesSaved += 1
        await refreshWidgets()
    }

    /// Without a bank the overview change already refreshes them.
    private func refreshWidgets() async {
        if hasBank != false { await synced?() }
    }

    /// nil removes the mark: the row counts as spending again.
    func markWithdrawal(_ rowID: String, into holdingID: String?, amountMinor: Int? = nil) async -> Bool {
        await write { _ = try $0.markWithdrawal(rowID, into: holdingID, amountMinor: amountMinor) }
    }

    func markInvestment(_ rowID: String, into investmentID: String, amountMinor: Int? = nil) async -> Bool {
        await write { _ = try $0.markInvestment(rowID, into: investmentID, amountMinor: amountMinor) }
    }

    func investments() async -> [Investment] {
        (try? await store.perform { try $0.investments() }) ?? []
    }

    /// Each investment's current value in its own currency.
    func investmentValues() async -> [String: Int] {
        (try? await store.perform { s in
            Dictionary(uniqueKeysWithValues: try s.investments().map { ($0.id, try s.investmentDetail($0.id)?.valueMinor ?? 0) })
        }) ?? [:]
    }

    /// A new investment worth `amountMinor` without the payment, which is then put into it and so adds on top.
    func addInvestment(from rowID: String, name: String, kind: InvestmentKind, currency: String, amountMinor: Int, at now: Date = Date()) async -> Bool {
        // The value is dated just before the mark, so the payment counts on top of it.
        await write { s in
            let i = try s.addInvestment(name: name, kind: kind, currency: currency, amountMinor: amountMinor, at: now.addingTimeInterval(-1))
            _ = try s.markInvestment(rowID, into: i.id, at: now)
        }
    }

    /// Open debts the row can repay: an outgoing payment repays one the user owes, an incoming one a debt owed to them.
    func openDebts(for row: MonthOverview.Row) async -> [DebtsOverview.Item] {
        let direction: DebtDirection = row.amountMinor < 0 ? .iOwe : .owedToMe
        return ((try? await store.perform { try $0.debts().open }) ?? []).filter { $0.direction == direction }
    }

    /// nil removes the mark: the row counts as spending or income again.
    func markRepayment(_ rowID: String, debtID: String?, amountMinor: Int? = nil) async -> Bool {
        await write { try $0.markRepayment(rowID, debtID: debtID, amountMinor: amountMinor) }
    }

    /// Lent or borrowed money: creates the debt linked to the row, which then counts as a transfer.
    func addLoan(from row: MonthOverview.Row, name: String, amountMinor: Int, currency: String, dueDay: String?) async -> Bool {
        let direction: DebtDirection = row.amountMinor < 0 ? .owedToMe : .iOwe
        let id = row.id
        return await write { _ = try $0.addDebt(direction, name: name, amountMinor: amountMinor, currency: currency, dueDay: dueDay, sourceTransactionID: id) }
    }

    /// "Not a withdrawal", "Not a repayment" or "Not a loan"; returns what puts the mark back, nil when nothing changed.
    func unmark(_ row: MonthOverview.Row) async -> (@MainActor () async -> Void)? {
        let id = row.id
        if let loanID = row.loanDebtID {
            guard await write({ try $0.setLoanSource(loanID, to: nil) }) else { return nil }
            return { [self] in _ = await write { try $0.setLoanSource(loanID, to: id) } }
        }
        if row.debtID != nil {
            guard let previous = (try? await store.perform { try $0.repayment(for: id) }) ?? nil,
                await markRepayment(id, debtID: nil)
            else { return nil }
            return { [self] in _ = await markRepayment(id, debtID: previous.debtID, amountMinor: previous.amountMinor) }
        }
        guard row.holdingID != nil || row.investmentID != nil else { return nil }
        let holdingID = row.holdingID, investmentID = row.investmentID
        let amount = ((try? await store.perform { try $0.withdrawalMark(for: id) }) ?? nil)?.amountMinor
        guard await markWithdrawal(id, into: nil) else { return nil }
        return { [self] in
            if let investmentID { _ = await markInvestment(id, into: investmentID, amountMinor: amount) }
            else { _ = await markWithdrawal(id, into: holdingID, amountMinor: amount) }
        }
    }

    func withdrawalEstimate(_ rowID: String, into currency: String) async -> Int? {
        (try? await store.perform { try $0.withdrawalEstimate(rowID, into: currency) }) ?? nil
    }

    func removeVanished(_ id: String) async {
        await write { try $0.removeVanished(id) }
    }

    func keepVanished(_ id: String) async {
        await write { try $0.keepVanished(id) }
    }

    func resolve(_ conflict: DecisionConflict, with option: DecisionConflict.Option) async {
        await write { try $0.resolve(conflict, with: option) }
    }

    /// "Always put X in Y" for the row's merchant and direction.
    /// Saves "Always put X in Y"; returns the new rule and the one it replaced, for Undo. nil when not saved.
    @discardableResult
    func alwaysPut(_ row: MonthOverview.Row, in categoryKey: String) async -> RuleChange? {
        let (merchant, sign) = (row.description, Sign(amountMinor: row.amountMinor))
        do {
            let change = try await store.perform { s in
                let replaced = try s.rule(merchant: merchant, sign: sign)
                return RuleChange(saved: try s.addRule(merchant: merchant, sign: sign, categoryKey: categoryKey), replaced: replaced)
            }
            saveFailed = false
            await reload()
            return change
        } catch {
            saveFailed = true
            return nil
        }
    }

    /// Puts back the rule a save replaced, or removes the new one.
    func undo(_ change: RuleChange) async {
        await write { s in
            if let old = change.replaced {
                try s.addRule(merchant: old.merchant, sign: Sign(rawValue: old.sign) ?? .outgoing, categoryKey: old.categoryKey, at: old.createdAt)
            } else {
                try s.deleteRule(change.saved.id)
            }
        }
    }

    func rules() async -> [CategoryRule] {
        (try? await store.perform { try $0.rules() }) ?? []
    }

    func changeRule(_ rule: CategoryRule, to categoryKey: String) async {
        await write { try $0.addRule(merchant: rule.merchant, sign: Sign(rawValue: rule.sign) ?? .outgoing, categoryKey: categoryKey) }
    }

    func deleteRule(_ id: String) async {
        await write { try $0.deleteRule(id) }
    }

    /// A new category of the user's; its key, or nil when it could not be saved.
    func addCategory(name: String, symbol: String, family: String) async -> String? {
        do {
            let category = try await store.perform { try $0.addCustomCategory(name: name, symbol: symbol, family: family) }
            saveFailed = false
            await reload()
            return category.key
        } catch {
            saveFailed = true
            return nil
        }
    }

    func updateCategory(_ key: String, name: String, symbol: String, family: String) async -> Bool {
        guard let id = CustomCategories.id(key: key) else { return false }
        return await write { try $0.updateCustomCategory(id, name: name, symbol: symbol, family: family) }
    }

    /// Its rows move to Other.
    func deleteCategory(_ key: String) async {
        guard let id = CustomCategories.id(key: key) else { return }
        await write { try $0.deleteCustomCategory(id) }
    }

    /// Hryvnias per month for a category, or for all spending when `key` is nil; nil removes it.
    func setBudget(_ amountMinor: Int?, for key: String?) async -> Bool {
        await write { try $0.setBudget(amountMinor, for: key) }
    }

    func setCategory(_ key: String, for rowID: String) async {
        await write { _ = try $0.setCategory(key, for: rowID) }
    }

    /// Review's pick, kept for undo.
    func sort(_ key: String, for rowID: String) async {
        do {
            let decision = try await store.perform { try $0.setCategory(key, for: rowID) }
            saveFailed = false
            reviewed.append(.sorted(decision, key: key))
            await reload()
        } catch {
            saveFailed = true
        }
    }

    /// Takes back the latest Review action; again for the one before.
    func undoReview() async {
        guard let last = reviewed.popLast() else { return }
        switch last {
        case .sorted(let decision, _): await write { try $0.undo(decision) }
        case .later(let rowID, let previous): await write { try $0.unmarkLater(rowID, restoring: previous) }
        }
    }

    func later(_ rowID: String) async {
        do {
            let previous = try await store.perform { try $0.markLater(rowID) }
            saveFailed = false
            reviewed.append(.later(rowID: rowID, previous: previous))
            await reload()
        } catch {
            saveFailed = true
        }
    }
}
