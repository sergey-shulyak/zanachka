import Foundation
import LocalAuthentication
import Observation

protocol LockAuthenticating: Sendable {
    /// True when the user proved presence, or when the device has no passcode to ask for.
    func authenticate(reason: String) async -> Bool
}

/// Face ID or Touch ID, with the device passcode as the fallback.
struct DeviceOwnerAuthenticator: LockAuthenticating {
    public init() {}

    public func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return Self.opensWithoutAsking(error) }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    /// Without a passcode there is nothing to ask for; any other error keeps the lock, with Unlock to try again.
    static func opensWithoutAsking(_ error: NSError?) -> Bool {
        error?.domain == LAError.errorDomain && error?.code == LAError.Code.passcodeNotSet.rawValue
    }
}

/// The app lock: engaged after 15 minutes in the background, released by Face ID.
@MainActor
@Observable
public final class AppLock {
    public static let defaultsKey = "zanachka.appLockEnabled"
    static let backgroundedAtKey = "zanachka.appLockBackgroundedAt"
    static let idleTimeout: TimeInterval = 15 * 60

    public var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.defaultsKey)
            if !isEnabled { isLocked = false }
        }
    }

    public private(set) var isLocked = false
    /// Each failed or cancelled prompt adds one, so the lock screen can answer it.
    public private(set) var failedAttempts = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let authenticator: any LockAuthenticating
    @ObservationIgnored private let isAvailable: Bool
    @ObservationIgnored private var unlocking = false
    /// True while the Face ID prompt is up.
    public var isUnlocking: Bool { unlocking }
    /// The Face ID sheet makes the app inactive and active again; only a real return from the background is checked and prompted.
    @ObservationIgnored private var needsIdleCheck = true
    @ObservationIgnored private var promptedThisForeground = false

    /// `isAvailable: false` turns the lock off for good (UI tests).
    init(defaults: UserDefaults = .standard, authenticator: any LockAuthenticating = DeviceOwnerAuthenticator(), isAvailable: Bool = true) {
        self.defaults = defaults
        self.authenticator = authenticator
        self.isAvailable = isAvailable
        // Off until the user accepts the offer after onboarding.
        isEnabled = defaults.object(forKey: Self.defaultsKey) as? Bool ?? false
    }

    public func lock() {
        if isAvailable && isEnabled { isLocked = true }
    }

    /// Stored in defaults so a relaunch after iOS ends the app still knows how long it was away.
    public func noteBackground(at date: Date = .now) {
        defaults.set(date.timeIntervalSince1970, forKey: Self.backgroundedAtKey)
        needsIdleCheck = true
        promptedThisForeground = false
    }

    /// Locks after 15 minutes away, or when there is no record of leaving (first launch); once per launch or return from the background.
    public func lockIfIdle(now: Date = .now) {
        guard needsIdleCheck else { return }
        needsIdleCheck = false
        let left = defaults.object(forKey: Self.backgroundedAtKey) as? Double
        if left.map({ now.timeIntervalSince1970 - $0 >= Self.idleTimeout }) ?? true { lock() }
    }

    /// The automatic prompt on coming to the foreground; after a cancel, the overlay's Unlock button asks again.
    public func unlockOnForeground() async {
        guard isLocked, !promptedThisForeground else { return }
        promptedThisForeground = true
        await unlock()
    }

    public func unlock() async {
        guard isLocked, !unlocking else { return }
        unlocking = true
        defer { unlocking = false }
        if await authenticator.authenticate(reason: String(localized: "lock.reason", bundle: .module)) { isLocked = false } else { failedAttempts += 1 }
    }
}
