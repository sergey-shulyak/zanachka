import Observation
import Synchronization

/// A spending category the user made; the name is shown as typed, never translated.
public struct CustomCategoryInfo: Sendable, Equatable, Hashable, Codable {
    public var key: String
    public var name: String
    public var symbol: String
    /// A family raw value: essentials, lifestyle, obligations, giving or other.
    public var family: String

    public init(key: String, name: String, symbol: String, family: String) {
        self.key = key
        self.name = name
        self.symbol = symbol
        self.family = family
    }
}

/// The user's categories as last loaded, for code that maps a key to a name, symbol or ink.
/// Their keys start with "custom.", which no built-in key does, so the two never meet.
public final class CustomCategories: Observable, Sendable {
    public static let shared = CustomCategories()
    public static let prefix = "custom."
    public static let families = ["essentials", "lifestyle", "obligations", "giving", "other"]

    public static func isCustom(_ key: String) -> Bool { key.hasPrefix(prefix) }
    public static func key(id: String) -> String { prefix + id }
    public static func id(key: String) -> String? { isCustom(key) ? String(key.dropFirst(prefix.count)) : nil }

    private let registrar = ObservationRegistrar()
    private let state = Mutex<[CustomCategoryInfo]>([])

    public init() {}

    /// Oldest first.
    public var all: [CustomCategoryInfo] {
        registrar.access(self, keyPath: \.all)
        return state.withLock { $0 }
    }

    public func info(_ key: String) -> CustomCategoryInfo? {
        all.first { $0.key == key }
    }

    public func update(_ categories: [CustomCategoryInfo]) {
        guard state.withLock({ $0 }) != categories else { return }
        registrar.withMutation(of: self, keyPath: \.all) { state.withLock { $0 = categories } }
    }
}
