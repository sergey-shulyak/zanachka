import Foundation
import Security
import Synchronization

public protocol TokenStore: Sendable {
    func token() -> String?
    func save(_ token: String) throws
    func delete()
}

public struct KeychainError: Error, Equatable, Sendable {
    public var status: OSStatus
}

/// A generic-password item on this device only, readable while it is unlocked; never synced or restored elsewhere.
public struct KeychainTokenStore: TokenStore {
    private static let service = "dev.void-echo.zanachka.token.monobank"
    private static let account = "personal"

    public init() {}

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// Saves a token stored under an earlier accessibility again, so it is readable only while the device is unlocked.
    public func upgradeAccessibility() {
        var query = query
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let attributes = result as? [String: Any],
            attributes[kSecAttrAccessible as String] as? String != kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String,
            let token = token()
        else { return }
        try? save(token)
    }

    public func token() -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func save(_ token: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

/// A token held for one sync (see `MonobankAPI.once`), and for tests and previews.
public final class InMemoryTokenStore: TokenStore {
    private let stored: Mutex<String?>

    public init(_ initial: String? = nil) {
        stored = Mutex(initial)
    }

    public func token() -> String? { stored.withLock { $0 } }
    public func save(_ token: String) throws { stored.withLock { $0 = token } }
    public func delete() { stored.withLock { $0 = nil } }
}
