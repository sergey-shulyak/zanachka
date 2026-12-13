import Domain
import Foundation
import SQLiteData
import Synchronization
import Testing

@testable import Store

private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

private func fact(_ statement: String, amount: Int, currency: String = "UAH", at: Date = t0) -> BankTransaction {
    BankTransaction(
        id: StableID.transaction(account: "fake-acc", statement: statement), accountID: StableID.account("fake-acc"),
        occurredAt: at, description: "ATM", mcc: 6011, amountMinor: amount, currency: currency)
}

private final class FakeSwitch: SyncSwitch {
    let calls = Mutex<[String]>([])
    let reachable = Mutex(true)
    let startError = Mutex<(any Error)?>(nil)
    func isReachable() async -> Bool { reachable.withLock { $0 } }
    func start() async throws {
        if let error = startError.withLock({ $0 }) { throw error }
        calls.withLock { $0.append("start") }
    }
    func stop() { calls.withLock { $0.append("stop") } }
    func deleteLocalData() async throws { calls.withLock { $0.append("deleteLocalData") } }
}

private func scratchDefaults() -> UserDefaults { UserDefaults(suiteName: UUID().uuidString)! }

@Suite struct StoreTests {
    @Test func holdingBalanceAfterAManualEntryAndAWithdrawal() throws {
        let store = try Store.inMemory()
        let cash = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 100_000, at: t0)
        let atm = fact("s1", amount: -50_000, at: t0 + 3600)
        try store.save(transactions: [atm])
        try store.markWithdrawal(atm.id, into: cash.id, at: t0 + 3700)
        try store.addManualEntry(from: cash.id, description: "Market", amountMinor: 30_000, categoryKey: "groceries", at: t0 + 7200, createdAt: t0 + 7200)
        #expect(try store.balance(of: cash.id, at: t0 + 10_000) == 120_000)

        try store.markWithdrawal(atm.id, into: nil, at: t0 + 8000)
        #expect(try store.balance(of: cash.id, at: t0 + 10_000) == 70_000)

        try store.recordValue(of: cash.id, amountMinor: 65_000, at: t0 + 9000)
        #expect(try store.balance(of: cash.id, at: t0 + 10_000) == 65_000)
    }

    @Test func coinWithdrawalKeepsTheTypedAmountWhenThePriceMoves() throws {
        let store = try Store.inMemory()
        let btc = try store.addHolding(name: "Wallet", currency: "BTC", amountMinor: 0, at: t0)
        let buy = fact("s1", amount: -4_000_000, at: t0 + 3600)
        try store.save(transactions: [buy])
        try store.save(rates: [NBURate(date: FX.nbuDate(t0), currency: "USD", rate: 40)])
        try store.save(prices: [CryptoPrice(coin: "BTC", usdt: 100_000, fetchedAt: t0)])
        // ₴40 000 at 40 per dollar and $100 000 per coin: 0.01 BTC before fees.
        #expect(try store.withdrawalEstimate(buy.id, into: "BTC") == 1_000_000)

        try store.markWithdrawal(buy.id, into: btc.id, at: t0 + 3700)
        try store.save(prices: [CryptoPrice(coin: "BTC", usdt: 200_000, fetchedAt: t0 + 7200)])
        // Without a typed amount it still follows today's price.
        #expect(try store.balance(of: btc.id, at: t0 + 10_000) == 500_000)

        try store.markWithdrawal(buy.id, into: btc.id, amountMinor: 990_000, at: t0 + 8000)
        try store.save(prices: [CryptoPrice(coin: "BTC", usdt: 50_000, fetchedAt: t0 + 9000)])
        #expect(try store.balance(of: btc.id, at: t0 + 10_000) == 990_000)
    }

    @Test func dollarWithdrawalCountsTheDollarLeg() throws {
        let store = try Store.inMemory()
        let usd = try store.addHolding(name: "Cash $", currency: "USD", amountMinor: 0, at: t0)
        var atm = fact("s2", amount: -4_200_000, at: t0 + 60)
        atm.opAmountMinor = -100_000
        atm.opCurrency = "USD"
        try store.save(transactions: [atm])
        try store.markWithdrawal(atm.id, into: usd.id, at: t0 + 60)
        #expect(try store.balance(of: usd.id, at: t0 + 120) == 100_000)
    }

    @Test func idsAreStableHashesWithoutBankIDs() throws {
        let a = StableID.transaction(account: "fake-acc", statement: "stmt-1")
        #expect(a == StableID.transaction(account: "fake-acc", statement: "stmt-1"))
        #expect(a.count == 64 && !a.contains("stmt") && !a.contains("fake"))

        let store = try Store.inMemory()
        try store.save(transactions: [fact("s1", amount: -1)])
        try store.save(transactions: [fact("s1", amount: -2)])
        #expect(try store.transactions().map(\.amountMinor) == [-2])
    }

    @Test func offlineConflictKeepsBothDecisions() throws {
        let phone = try Store.inMemory()
        let mac = try Store.inMemory()
        let row = fact("s1", amount: -10_000)
        for s in [phone, mac] { try s.save(transactions: [row]) }
        let base = try phone.setCategory("groceries", for: row.id, at: t0)
        try mac.database.write { db in try CategoryDecision.insert { base }.execute(db) }

        // Both devices decide offline on top of the same base, then sync copies rows both ways.
        let a = try phone.setCategory("eatingOut", for: row.id, at: t0 + 10)
        let b = try mac.setCategory("household", for: row.id, at: t0 + 20)
        let m1 = try phone.markWithdrawal(row.id, into: "h1", at: t0 + 30)
        try phone.database.write { db in try CategoryDecision.insert { b }.execute(db) }
        try mac.database.write { db in
            try CategoryDecision.insert { a }.execute(db)
            try WithdrawalMark.insert { m1 }.execute(db)
        }

        for s in [phone, mac] {
            #expect(try s.category(for: row.id)?.categoryKey == "household")
            #expect(try s.categoryConflicts().map { $0.map(\.categoryKey) } == [["eatingOut", "household"]])
            #expect(try s.withdrawalConflicts().isEmpty)
        }
        #expect(try mac.database.read { try WithdrawalMark.all.fetchAll($0) }.first?.holdingID == "h1")

        try phone.setCategory("eatingOut", for: row.id, at: t0 + 40)
        #expect(try phone.categoryConflicts().isEmpty)
        #expect(try phone.category(for: row.id)?.categoryKey == "eatingOut")
    }

    @Test func offlineChainOnOneDeviceStillShowsTheOthersDecision() throws {
        let phone = try Store.inMemory()
        let mac = try Store.inMemory()
        let row = fact("s1", amount: -10_000)
        for s in [phone, mac] { try s.save(transactions: [row]) }
        let base = try phone.setCategory("groceries", for: row.id, at: t0)
        try mac.database.write { db in try CategoryDecision.insert { base }.execute(db) }

        // The phone decides twice offline, the Mac once in between; the Mac's must not vanish.
        let a1 = try phone.setCategory("eatingOut", for: row.id, at: t0 + 10)
        let b1 = try mac.setCategory("household", for: row.id, at: t0 + 15)
        let a2 = try phone.setCategory("health", for: row.id, at: t0 + 20)
        try phone.database.write { db in try CategoryDecision.insert { b1 }.execute(db) }
        try mac.database.write { db in
            try CategoryDecision.insert { a1 }.execute(db)
            try CategoryDecision.insert { a2 }.execute(db)
        }
        for s in [phone, mac] {
            #expect(try s.category(for: row.id)?.categoryKey == "health")
            #expect(try s.categoryConflicts().map { $0.map(\.categoryKey) } == [["household", "health"]])
        }
        try mac.setCategory("household", for: row.id, at: t0 + 30)
        #expect(try mac.categoryConflicts().isEmpty)
    }

    @Test func withdrawalIntoAThirdCurrencyIsConvertedAtTheDaysRate() throws {
        let store = try Store.inMemory()
        let eur = try store.addHolding(name: "Cash €", currency: "EUR", amountMinor: 0, at: t0)
        let atm = fact("s3", amount: -450_000, at: t0 + 60)
        try store.save(transactions: [atm])
        try store.markWithdrawal(atm.id, into: eur.id, at: t0 + 60)
        #expect(try store.balance(of: eur.id, at: t0 + 120) == 0)

        try store.save(rates: [NBURate(date: FX.nbuDate(t0), currency: "EUR", rate: 45)])
        #expect(try store.balance(of: eur.id, at: t0 + 120) == 10_000)
    }

    @Test func editingOrDeletingAPurchaseGivesTheMoneyBack() throws {
        let store = try Store.inMemory()
        let cash = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 100_000, at: t0)
        let e = try store.addManualEntry(from: cash.id, description: "Typo", amountMinor: 90_000, categoryKey: "groceries", at: t0 + 60)
        #expect(try store.balance(of: cash.id, at: t0 + 120) == 10_000)
        try store.updateManualEntry(e.id, from: cash.id, description: "Market", amountMinor: 9_000, categoryKey: "groceries", at: t0 + 60)
        #expect(try store.balance(of: cash.id, at: t0 + 120) == 91_000)
        try store.deleteManualEntry(e.id)
        #expect(try store.balance(of: cash.id, at: t0 + 120) == 100_000)
    }

    /// A new table must either be exported (and so imported) or be listed here as local to the device.
    @Test func everySyncedTableIsInTheExportFile() throws {
        let local: Set = ["aiSuggestions", "changeCounter", "cryptoPrices", "nbuRates", "syncCursors", "vanishedRows"]
        let tables = try Store.inMemory().database.read {
            try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite%' AND name NOT LIKE 'grdb%' AND name NOT LIKE '%sqlitedata%'")
        }
        let exported = Set(Mirror(reflecting: ExportFile(exportedAt: t0)).children.compactMap(\.label))
        for table in tables where !local.contains(table) {
            #expect(exported.contains(table == "bankTransactions" ? "transactions" : table), "\(table) is not in the export file")
        }
    }

    @MainActor @Test(arguments: [CloudSync.AccountChange.signOut, .switchAccounts])
    func accountChangeStopsSyncAndKeepsRows(_ change: CloudSync.AccountChange) async throws {
        let store = try Store.inMemory()
        try store.save(transactions: [fact("s1", amount: -1), fact("s2", amount: -2)])
        let cash = try store.addHolding(name: "Cash", currency: "UAH", amountMinor: 500, at: t0)
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: scratchDefaults())
        try await sync.setEnabled(true)
        sync.accountChanged(change)

        #expect(engine.calls.withLock { $0 } == ["start", "stop"])
        #expect(!sync.isEnabled && sync.pendingAccountChange == change)
        #expect(try store.transactions().count == 2)
        #expect(try store.balance(of: cash.id, at: t0 + 1) == 500)
    }

    @MainActor @Test func syncIsOffUntilTurnedOn() async throws {
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: scratchDefaults())
        #expect(!sync.isEnabled && engine.calls.withLock { $0 }.isEmpty)
    }

    @MainActor @Test func syncStaysOnAcrossLaunchesAndSwitchCanReplaceData() async throws {
        let defaults = scratchDefaults()
        try await CloudSync(engine: FakeSwitch(), defaults: defaults).setEnabled(true)
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: defaults)
        await sync.resume()
        sync.accountChanged(.switchAccounts)
        try await sync.replaceWithICloud()
        #expect(engine.calls.withLock { $0 } == ["start", "stop", "deleteLocalData", "start"])
        #expect(sync.isEnabled && sync.pendingAccountChange == nil)
    }

    @MainActor @Test func replacingWithoutICloudDeletesNothing() async throws {
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: scratchDefaults())
        engine.reachable.withLock { $0 = false }
        await #expect(throws: CloudSync.Failure.unavailable) { try await sync.replaceWithICloud() }
        #expect(engine.calls.withLock { $0 }.isEmpty)
    }

    @MainActor @Test func aFailedStartAfterReplacingIsRetriedOnResume() async throws {
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: scratchDefaults())
        engine.startError.withLock { $0 = CloudSync.Failure.unavailable }
        await #expect(throws: CloudSync.Failure.unavailable) { try await sync.replaceWithICloud() }
        #expect(sync.isEnabled && sync.startFailed)
        engine.startError.withLock { $0 = nil }
        await sync.resume()
        #expect(!sync.startFailed && engine.calls.withLock { $0 } == ["deleteLocalData", "start"])
    }

    @MainActor @Test func aFailedResumeKeepsTheChoiceAndTheNextOneRetries() async throws {
        let defaults = scratchDefaults()
        try await CloudSync(engine: FakeSwitch(), defaults: defaults).setEnabled(true)
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: defaults)
        engine.startError.withLock { $0 = CloudSync.Failure.unavailable }
        await sync.resume()
        #expect(sync.isEnabled && sync.startFailed)
        engine.startError.withLock { $0 = nil }
        await sync.resume()
        #expect(sync.isEnabled && !sync.startFailed && engine.calls.withLock { $0 } == ["start"])
    }

    @MainActor @Test func turningOnWithoutAnEngineFailsVisibly() async throws {
        let sync = CloudSync(engine: nil, defaults: scratchDefaults())
        await #expect(throws: CloudSync.Failure.unavailable) { try await sync.setEnabled(true) }
        #expect(!sync.isEnabled && sync.startFailed)
    }

    @MainActor @Test func keepingLocalDataLeavesSyncOff() async throws {
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: scratchDefaults())
        try await sync.setEnabled(true)
        sync.accountChanged(.switchAccounts)
        sync.keepLocalData()
        await sync.resume()
        #expect(engine.calls.withLock { $0 } == ["start", "stop"])
        #expect(!sync.isEnabled && sync.pendingAccountChange == nil)
    }

    @Test func pruningHoldsRowsTheUserDecidedOn() throws {
        let store = try Store.inMemory()
        let decided = fact("s1", amount: -100), plain = fact("s2", amount: -200)
        try store.save(transactions: [decided, plain])
        try store.setCategory("groceries", for: decided.id, at: t0)
        try store.deleteTransactions(account: StableID.account("fake-acc"), after: t0 - 60, through: t0 + 60, keeping: [])

        #expect(try store.transactions().map(\.id) == [decided.id])
        let vanished = try store.vanishedPayments()
        #expect(vanished.map(\.id) == [decided.id] && vanished.first?.categoryKey == "groceries")
    }

    @Test func keptRowIsNotAskedAgainAndARowThatCameBackIsCleared() throws {
        let store = try Store.inMemory()
        let a = fact("s1", amount: -100), b = fact("s2", amount: -200)
        try store.save(transactions: [a, b])
        try store.setCategory("groceries", for: a.id, at: t0)
        try store.markWithdrawal(b.id, into: nil, at: t0)
        let account = StableID.account("fake-acc")
        try store.deleteTransactions(account: account, after: t0 - 60, through: t0 + 60, keeping: [])
        try store.keepVanished(a.id)
        try store.deleteTransactions(account: account, after: t0 - 60, through: t0 + 60, keeping: [b.id])

        #expect(try store.vanishedPayments().isEmpty)
        #expect(try store.transactions().count == 2)
    }

    @Test func removingAVanishedRowDeletesItsDecisions() throws {
        let store = try Store.inMemory()
        let a = fact("s1", amount: -100)
        try store.save(transactions: [a])
        try store.setCategory("groceries", for: a.id, at: t0)
        try store.deleteTransactions(account: StableID.account("fake-acc"), after: t0 - 60, through: t0 + 60, keeping: [])
        try store.removeVanished(a.id)

        #expect(try store.transactions().isEmpty && store.vanishedPayments().isEmpty)
        #expect(try store.category(for: a.id) == nil)
    }

    @Test func offlineConflictIsListedAndResolvedByTheUsersPick() throws {
        let store = try Store.inMemory()
        let a = fact("s1", amount: -100)
        try store.save(transactions: [a])
        let base = try store.setCategory("groceries", for: a.id, at: t0)
        // Two devices decide on top of the same decision while offline.
        try store.database.write { db in
            for (id, key) in [("phone", "cafes"), ("ipad", "transport")] {
                try CategoryDecision.insert {
                    CategoryDecision(id: id, transactionID: a.id, categoryKey: key, replaces: base.id, decidedAt: t0 + 60)
                }.execute(db)
            }
        }
        let conflict = try #require(try store.decisionConflicts().first)
        let choices = conflict.options.map(\.choice)
        #expect(choices.count == 2 && choices.contains(.category(key: "cafes", kind: nil)) && choices.contains(.category(key: "transport", kind: nil)))

        let pick = try #require(conflict.options.first { $0.choice == .category(key: "transport", kind: nil) })
        try store.resolve(conflict, with: pick, at: t0 + 120)
        #expect(try store.decisionConflicts().isEmpty)
        #expect(try store.category(for: a.id)?.categoryKey == "transport")
    }

    @MainActor @Test func resumingTwiceStartsTheEngineOnce() async throws {
        let engine = FakeSwitch()
        let sync = CloudSync(engine: engine, defaults: scratchDefaults())
        try await sync.setEnabled(true)
        await sync.resume()
        #expect(engine.calls.withLock { $0 } == ["start"])
    }

    @Test func databaseMovesIntoTheProtectedFolderWithItsExtraFiles() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let names = ["zanachka.sqlite", "zanachka.sqlite-wal", "zanachka.sqlite-shm", ".zanachka.metadata-iCloud.x.sqlite", "other.txt"]
        for name in names { try Data(name.utf8).write(to: base.appending(path: name)) }

        let file = try DatabaseLocation.prepare(in: base)
        let dir = file.deletingLastPathComponent()
        #expect(file.lastPathComponent == "zanachka.sqlite")
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) == Set(names.dropLast()))
        #expect(FileManager.default.fileExists(atPath: base.appending(path: "other.txt").path(percentEncoded: false)))
        #expect(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        // A second launch leaves everything in place.
        #expect(try DatabaseLocation.prepare(in: base) == file)
        #expect(try Data(contentsOf: file) == Data("zanachka.sqlite".utf8))
    }

    @Test func interruptedDatabaseMoveFinishesOnTheNextLaunch() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let names = ["zanachka.sqlite", "zanachka.sqlite-wal", "zanachka.sqlite-shm", ".zanachka.metadata-iCloud.x.sqlite"]
        for name in names { try Data(name.utf8).write(to: base.appending(path: name)) }

        let files = RecordingFiles()
        files.failsMain = true
        #expect(throws: CocoaError.self) { try DatabaseLocation.prepare(in: base, fileManager: files) }
        #expect(Set(files.moved) == Set(names.dropFirst()))

        let file = try DatabaseLocation.prepare(in: base, fileManager: files)
        #expect(files.moved.last == "zanachka.sqlite")
        let dir = file.deletingLastPathComponent()
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) == Set(names))
        #expect(try Data(contentsOf: dir.appending(path: "zanachka.sqlite-wal")) == Data("zanachka.sqlite-wal".utf8))
    }
}

/// Records moves; `failsMain` makes the database file's move throw once, as if the launch was cut short.
private final class RecordingFiles: FileManager, @unchecked Sendable {
    var moved: [String] = []
    var failsMain = false

    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if failsMain, srcURL.lastPathComponent == "zanachka.sqlite" {
            failsMain = false
            throw CocoaError(.fileWriteUnknown)
        }
        moved.append(srcURL.lastPathComponent)
        try super.moveItem(at: srcURL, to: dstURL)
    }
}
