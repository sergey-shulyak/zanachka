import Foundation
import MonoAPI
import Store
import SwiftUI
import Synchronization

/// The monobank token and the accounts the user chose; Keychain work runs off the main thread.
public enum Connection {
    /// Checks a typed token with one request before it is saved.
    public static func check(_ token: String) async throws(MonobankError) -> ClientInfo {
        let info = try await MonobankAPI(tokens: InMemoryTokenStore(token)).clientInfo().value
        recent.withLock { $0 = (info, Date()) }
        return info
    }

    private static let recent = Mutex<(info: ClientInfo, at: Date)?>(nil)

    /// The token check's answer while monobank would still refuse a second one (60 s), handed over once.
    public static func takeRecentInfo(now: Date = Date()) -> ClientInfo? {
        recent.withLock { value in
            defer { value = nil }
            return value.flatMap { now.timeIntervalSince($0.at) < 60 ? $0.info : nil }
        }
    }

    public static func clientInfo() async throws(MonobankError) -> ClientInfo {
        try await MonobankAPI(tokens: KeychainTokenStore()).clientInfo().value
    }

    public static func save(_ token: String) async throws {
        try await Task.detached { try KeychainTokenStore().save(token) }.value
    }

    public static func isConnected() async -> Bool {
        await Task.detached { KeychainTokenStore().token() != nil }.value
    }

    public static func disconnect() async {
        await Task.detached { KeychainTokenStore().delete() }.value
    }
}

/// The monobank accounts the user syncs, kept as the store's stable ids (hashes), so no bank id lands in
/// UserDefaults, which iCloud Backup includes. Nil until chosen, which means all.
public enum SyncChoice {
    static let key = "zanachka.syncAccountIDs"
    /// Raw monobank ids written by earlier builds; replaced by their hashes on first read.
    static let legacyKey = "zanachka.syncAccounts"

    /// The chosen accounts as the store keys them; nil means all.
    public static func chosenAccountIDs(_ defaults: UserDefaults = .standard) -> Set<String>? {
        if let raw = defaults.array(forKey: legacyKey) as? [String] {
            defaults.set(raw.map(StableID.account).sorted(), forKey: key)
            defaults.removeObject(forKey: legacyKey)
        }
        return (defaults.array(forKey: key) as? [String]).map(Set.init)
    }

    /// Of these monobank account ids, the ones chosen; all of them when nothing is chosen.
    public static func selection(of available: [String], _ defaults: UserDefaults = .standard) -> Set<String> {
        guard let chosen = chosenAccountIDs(defaults) else { return Set(available) }
        return Set(available.filter { chosen.contains(StableID.account($0)) })
    }

    public static func save(_ ids: Set<String>, _ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: legacyKey)
        defaults.set(ids.map(StableID.account).sorted(), forKey: key)
    }

    /// After a token change: keeps the chosen accounts the new token still has, else syncs all of them.
    public static func keep(_ available: Set<String>, _ defaults: UserDefaults = .standard) {
        let kept = selection(of: Array(available), defaults)
        if chosenAccountIDs(defaults) == nil || kept.isEmpty { clear(defaults) } else { save(kept, defaults) }
    }

    public static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: legacyKey)
    }
}

public struct ConnectionError: View {
    let error: MonobankError

    public init(_ error: MonobankError) { self.error = error }

    public var body: some View {
        switch error {
        case .rateLimited: Text("connect.error.rateLimited", bundle: #bundle)
        case .http(status: 401), .http(status: 403), .noToken: Text("connect.error.token", bundle: #bundle)
        default: Text("connect.error.network", bundle: #bundle)
        }
    }
}
