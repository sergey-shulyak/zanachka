import Domain
import Foundation
import MonoAPI
import Store

public protocol MonobankClient: Sendable {
    func clientInfo() async throws(MonobankError) -> ClientInfo
    func statement(account: String, from: Date, to: Date) async throws(MonobankError) -> [StatementItem]
}

extension MonobankAPI: MonobankClient {
    public func clientInfo() async throws(MonobankError) -> ClientInfo {
        let response: MonobankResponse<ClientInfo> = try await clientInfo()
        return response.value
    }
}

/// What a sync is doing: refreshing recent rows, or loading one month of history.
public enum SyncPhase: Sendable, Equatable {
    case recent
    case history(MonthKey)
    /// One month loaded on request, past the first sync.
    case older(MonthKey)
}

/// One finished step: its phase with counts inside it, and counts for the whole sync, planned before fetching.
public struct SyncStep: Sendable, Equatable {
    public var phase: SyncPhase
    public var done: Int
    public var total: Int
    public var overallDone: Int
    public var overallTotal: Int
}

/// Loads the current month first, then older months, one paced request at a time.
/// Progress is saved per window, so a stopped sync resumes where it left off.
public actor BankSync {
    public typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    private let client: any MonobankClient
    private let store: Store
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private let sleep: Sleep

    public init(
        client: any MonobankClient, store: Store, calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping Sleep = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.client = client
        self.store = store
        self.calendar = calendar
        self.now = now
        self.sleep = sleep
    }

    /// The sync on open: newest rows, then the current month and `months - 1` before it for every account.
    /// Accounts that reached the bank within `fresh` seconds and hold all months are skipped.
    /// `progress` gets a `SyncStep` before and after each step; a step is one account that sends requests in a phase.
    /// `only` limits statements to the accounts the user chose, as stable ids; nil means every account.
    /// `info` is a client-info answer from the last minute, e.g. the token check, so the bank's 60 s limit is not hit twice.
    public func sync(
        months: Int = 3, fresh: TimeInterval = 600, only: Set<String>? = nil, info given: ClientInfo? = nil,
        progress: (@Sendable (SyncStep) -> Void)? = nil
    ) async throws {
        let now = now()
        let earliest = MonthKey(now, calendar: calendar).shifted(-(months - 1)).interval(in: calendar).start
        let isFresh = { (c: SyncCursor) in
            guard let newest = c.newest, let oldest = c.oldest else { return false }
            return now.timeIntervalSince(newest) < fresh && oldest <= earliest
        }
        // Balances and credit limits refresh on every sync, even when no statement is due.
        let info: ClientInfo
        if let given { info = given } else { info = try await paced { () async throws(MonobankError) in try await self.client.clientInfo() } }
        try store.save(accounts: Self.accounts(info))
        let known = try store.cursors()
        if !known.isEmpty, known.allSatisfy(isFresh) { return }
        let accounts = try info.accounts.filter { only?.contains(StableID.account($0.id)) ?? true }.filter { try !isFresh(store.cursor(for: $0.id)) }
        let starts = (0..<months).map { MonthKey(now, calendar: calendar).shifted(-$0).interval(in: calendar).start }
        let caughtUp = try accounts.filter { try store.cursor(for: $0.id).newest != nil }
        // Fetching a month only lowers that account's oldest date to the month start, so later months stay pending.
        let pendingByMonth = try starts.map { start in try accounts.filter { try (store.cursor(for: $0.id).oldest ?? now) > start } }
        let overallTotal = caughtUp.count + pendingByMonth.map(\.count).reduce(0, +)
        var overallDone = 0
        func report(_ phase: SyncPhase, _ done: Int, _ total: Int) {
            progress?(SyncStep(phase: phase, done: done, total: total, overallDone: overallDone, overallTotal: overallTotal))
        }
        if !caughtUp.isEmpty { report(.recent, 0, caughtUp.count) }
        for (i, account) in caughtUp.enumerated() {
            let newest = try store.cursor(for: account.id).newest!
            // Holds settle or get cancelled days later, so recent days are read again and rows the bank dropped go.
            try await fetch(account, from: newest - Self.recheck, to: now, newestFirst: false, prune: true)
            overallDone += 1
            report(.recent, i + 1, caughtUp.count)
        }
        for (offset, start) in starts.enumerated() {
            let phase = SyncPhase.history(MonthKey(now, calendar: calendar).shifted(-offset))
            let pending = pendingByMonth[offset]
            if !pending.isEmpty { report(phase, 0, pending.count) }
            for (i, account) in pending.enumerated() {
                let oldest = try store.cursor(for: account.id).oldest ?? now
                try await fetch(account, from: start, to: oldest, newestFirst: true)
                overallDone += 1
                report(phase, i + 1, pending.count)
            }
        }
    }

    /// Extends every account `months` further back than the oldest month loaded; one progress step per card fetched.
    /// False when the bank returned nothing older.
    @discardableResult
    public func loadOlder(months: Int = 1, only: Set<String>? = nil, progress: (@Sendable (SyncStep) -> Void)? = nil) async throws -> Bool {
        let info = try await paced { () async throws(MonobankError) in try await self.client.clientInfo() }
        let chosen = info.accounts.filter { only?.contains(StableID.account($0.id)) ?? true }
        let cursors = try chosen.map { try store.cursor(for: $0.id) }
        guard let oldest = cursors.compactMap(\.oldest).min() else {
            try await sync(only: only, info: info, progress: progress)
            return true
        }
        let target = MonthKey(oldest, calendar: calendar).shifted(-months)
        let start = target.interval(in: calendar).start
        let pending = zip(chosen, cursors).filter { ($1.oldest ?? now()) > start }
        var found = false
        let report = { (done: Int) in
            progress?(SyncStep(phase: .older(target), done: done, total: pending.count, overallDone: done, overallTotal: pending.count))
        }
        if !pending.isEmpty { report(0) }
        for (i, (account, cursor)) in pending.enumerated() {
            if try await fetch(account, from: start, to: cursor.oldest ?? now(), newestFirst: true) > 0 { found = true }
            report(i + 1)
        }
        return found
    }

    static let recheck: TimeInterval = 10 * 86_400

    @discardableResult
    private func fetch(_ account: MonobankAccount, from: Date, to: Date, newestFirst: Bool, prune: Bool = false) async throws -> Int {
        var count = 0
        var windows: [DateInterval] = []
        var end = to
        while end > from {
            let start = max(from, end - MonobankAPI.window)
            windows.append(DateInterval(start: start, end: end))
            end = start
        }
        if !newestFirst { windows.reverse() }
        for window in windows {
            var pageEnd = window.end
            var seen = Set<String>()
            while true {
                let to = pageEnd
                let items = try await paced { () async throws(MonobankError) in
                    try await self.client.statement(account: account.id, from: window.start, to: to)
                }
                let rows = items.map { Self.transaction($0, account: account) }
                seen.formUnion(rows.map(\.id))
                count += rows.count
                try store.save(transactions: rows)
                guard items.count >= MonobankAPI.pageSize, let last = items.map(\.time).min() else { break }
                pageEnd = Date(timeIntervalSince1970: TimeInterval(last))
            }
            if prune {
                try store.deleteTransactions(account: StableID.account(account.id), after: window.start, through: window.end, keeping: seen)
            }
            var cursor = try store.cursor(for: account.id)
            cursor.oldest = min(cursor.oldest ?? window.start, window.start)
            cursor.newest = max(cursor.newest ?? window.end, window.end)
            try store.save(cursor: cursor)
        }
        return count
    }

    /// Waits out the bank's limit and retries; any other error ends the run.
    private func paced<T: Sendable>(_ call: @Sendable () async throws(MonobankError) -> T) async throws -> T {
        while true {
            do {
                return try await call()
            } catch .rateLimited(let wait, _) {
                try await sleep(wait)
            }
        }
    }

    static func accounts(_ info: ClientInfo) -> [Account] {
        info.accounts.map { a in
            Account(
                id: StableID.account(a.id), kind: "card", title: a.type, currency: CurrencyCode.letters(a.currencyCode),
                iban: a.iban, maskedPans: (a.maskedPan ?? []).joined(separator: ","), balanceMinor: a.balance, creditLimitMinor: a.creditLimit ?? 0)
        }
            + (info.jars ?? []).map { j in
                Account(id: StableID.account(j.id), kind: "jar", title: j.title, currency: CurrencyCode.letters(j.currencyCode), balanceMinor: j.balance)
            }
    }

    static func transaction(_ item: StatementItem, account: MonobankAccount) -> BankTransaction {
        let currency = CurrencyCode.letters(account.currencyCode)
        let opCurrency = CurrencyCode.letters(item.currencyCode)
        let foreign = opCurrency != currency
        return BankTransaction(
            id: StableID.transaction(account: account.id, statement: item.id),
            accountID: StableID.account(account.id),
            occurredAt: Date(timeIntervalSince1970: TimeInterval(item.time)),
            description: item.description, counterparty: item.counterName, counterIban: item.counterIban,
            mcc: item.mcc, amountMinor: item.amount, currency: currency,
            opAmountMinor: foreign ? item.operationAmount : nil, opCurrency: foreign ? opCurrency : nil,
            isHold: item.hold)
    }
}
