import CloudKit
import Foundation
import Observation
import SQLiteData

public protocol SyncSwitch: AnyObject, Sendable {
    func start() async throws
    func stop()
    /// Only after the user chose to replace this device's data with the new iCloud account's.
    func deleteLocalData() async throws
}

extension SyncEngine: SyncSwitch {}

/// iCloud sync, off by default. Sign-out or an account switch stops it and keeps every local row.
@MainActor
@Observable
public final class CloudSync {
    public enum AccountChange: Sendable, Equatable { case signOut, switchAccounts }

    public nonisolated static let containerID = "iCloud.dev.void-echo.zanachka"

    /// Per device; the engine starts at launch only when this is on.
    public private(set) var isEnabled: Bool {
        get { access(keyPath: \.isEnabled); return defaults.bool(forKey: Self.enabledKey) }
        set { withMutation(keyPath: \.isEnabled) { defaults.set(newValue, forKey: Self.enabledKey) } }
    }
    /// Set after sign-out or a switch; the app asks the user what to do and clears it.
    public private(set) var pendingAccountChange: AccountChange?

    @ObservationIgnored private let engine: (any SyncSwitch)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var running = false
    static let enabledKey = "zanachka.icloud"

    public init(engine: (any SyncSwitch)?, defaults: UserDefaults = .standard) {
        self.engine = engine
        self.defaults = defaults
    }

    /// After each unlock in the foreground: resumes sync if the user turned it on and it is not running.
    public func resume() async {
        guard isEnabled, !running, let engine else { return }
        running = true
        do { try await engine.start() } catch { running = false; isEnabled = false }
    }

    /// The engine is created stopped; it starts only when the user turns iCloud on.
    public static func makeEngine(for store: Store, delegate: KeepRowsDelegate) throws -> SyncEngine {
        try SyncEngine(
            for: store.database,
            tables: Account.self, BankTransaction.self, CategoryDecision.self, WithdrawalMark.self,
            CategoryRule.self, Holding.self, HoldingValue.self, ManualEntry.self,
            TaxSetting.self, TaxPayment.self, TaxIncome.self, TaxRecipient.self, TaxProfile.self, TaxPaymentQuarter.self,
            ReviewLater.self, Debt.self, DebtRepayment.self, Investment.self, InvestmentValue.self,
            CustomCategory.self, Budget.self, RecurringMark.self,
            containerIdentifier: containerID,
            startImmediately: false,
            delegate: delegate)
    }

    public func setEnabled(_ enabled: Bool) async throws {
        guard let engine else { return }
        if enabled {
            pendingAccountChange = nil
            try await engine.start()
        } else {
            engine.stop()
        }
        running = enabled
        isEnabled = enabled
    }

    public func accountChanged(_ change: AccountChange) {
        engine?.stop()
        running = false
        isEnabled = false
        pendingAccountChange = change
    }

    /// The user keeps everything on this device; iCloud stays off until turned on again.
    public func keepLocalData() {
        pendingAccountChange = nil
    }

    /// The user chose the new account's data: this device's rows go, then iCloud's arrive.
    public func replaceWithICloud() async throws {
        guard let engine else { return }
        pendingAccountChange = nil
        try await engine.deleteLocalData()
        try await setEnabled(true)
    }
}

/// Without a delegate the library deletes local rows on sign-out.
public final class KeepRowsDelegate: SyncEngineDelegate {
    @MainActor public weak var sync: CloudSync?

    @MainActor public init() {}

    public func syncEngine(_ syncEngine: SyncEngine, accountChanged changeType: CKSyncEngine.Event.AccountChange.ChangeType) async {
        switch changeType {
        case .signOut: await MainActor.run { sync?.accountChanged(.signOut) }
        case .switchAccounts: await MainActor.run { sync?.accountChanged(.switchAccounts) }
        case .signIn: break
        @unknown default: break
        }
    }
}
