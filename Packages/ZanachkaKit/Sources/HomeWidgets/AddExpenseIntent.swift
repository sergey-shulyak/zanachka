import AppIntents
import Foundation
import Observation

/// Things asked from outside the app, waiting until the app is unlocked.
@MainActor @Observable public final class PendingActions {
    public static let shared = PendingActions()
    public var addExpense = false
    /// A tapped notification's `AppLink`; the app opens it like a widget link.
    public var link: URL?
}

/// Control Center button: only opens the app; the app shows the manual entry sheet after Face ID.
public struct AddExpenseIntent: AppIntent {
    // Looked up in the main bundle of the app and of the widget extension; both catalogs carry the key.
    public static let title: LocalizedStringResource = "intent.addExpense"
    public static let supportedModes: IntentModes = .foreground(.immediate)

    public init() {}

    @MainActor public func perform() async throws -> some IntentResult {
        PendingActions.shared.addExpense = true
        return .result()
    }
}

public struct HomeWidgetsIntents: AppIntentsPackage {}
