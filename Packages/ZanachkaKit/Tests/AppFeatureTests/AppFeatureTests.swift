import Foundation
import MonthFeature
import OnboardingFeature
import Store
import SwiftUI
import Testing

@testable import AppFeature

@Test func everyStringIsTranslatedToUkrainian() throws {
    let root = URL(filePath: #filePath).appending(path: "../../../../..").standardized
    let files = ["App", "ZanachkaWidgets", "Packages/ZanachkaKit/Sources"].flatMap { folder in
        let enumerator = FileManager.default.enumerator(
            at: root.appending(path: folder), includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "xcstrings" }
    }
    #expect(files.contains { $0.path.contains("/ZanachkaWidgets/") })

    for file in files {
        let catalog = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: [String: Any]])
        for (key, entry) in strings where entry["shouldTranslate"] as? Bool != false {
            let ukrainian = (entry["localizations"] as? [String: Any])?["uk"]
            let units = stringUnits(in: ukrainian)
            let complete =
                !units.isEmpty
                && units.allSatisfy {
                    $0["state"] as? String == "translated" && ($0["value"] as? String)?.isEmpty == false
                }
            #expect(complete, "\(file.lastPathComponent): \(key)")
        }
    }
}

/// Plural and device variations nest their string units at varying depths.
private func stringUnits(in node: Any?) -> [[String: Any]] {
    guard let dictionary = node as? [String: Any] else { return [] }
    return dictionary.flatMap { key, value in
        key == "stringUnit" ? [value as? [String: Any] ?? [:]] : stringUnits(in: value)
    }
}

@Test func syncWaitsForUnlockInTheForeground() {
    #expect(SyncGate.allows(phase: .active, isLocked: false, onboarded: true))
    #expect(!SyncGate.allows(phase: .active, isLocked: true, onboarded: true))
    #expect(!SyncGate.allows(phase: .background, isLocked: false, onboarded: true))
    #expect(!SyncGate.allows(phase: .inactive, isLocked: false, onboarded: true))
    #expect(!SyncGate.allows(phase: .active, isLocked: false, onboarded: false))
}

private struct FixedAuthenticator: LockAuthenticating {
    let passes: Bool
    func authenticate(reason: String) async -> Bool { passes }
}

@MainActor @Test func failedFaceIDIsCountedAndKeepsTheLock() async throws {
    let defaults = try #require(UserDefaults(suiteName: "lock.\(UUID())"))
    defaults.set(true, forKey: AppLock.defaultsKey)
    let denied = AppLock(defaults: defaults, authenticator: FixedAuthenticator(passes: false))
    denied.lock()
    await denied.unlock()
    #expect(denied.isLocked && denied.failedAttempts == 1)

    let passed = AppLock(defaults: defaults, authenticator: FixedAuthenticator(passes: true))
    passed.lock()
    await passed.unlock()
    #expect(!passed.isLocked && passed.failedAttempts == 0)
}

@Test func syncChoiceKeepsNoRawBankIds() throws {
    let defaults = try #require(UserDefaults(suiteName: "SyncChoiceTests-\(UUID().uuidString)"))
    defaults.set(["rawA", "rawB"], forKey: "zanachka.syncAccounts")
    #expect(SyncChoice.chosenAccountIDs(defaults) == [StableID.account("rawA"), StableID.account("rawB")])
    #expect(defaults.object(forKey: "zanachka.syncAccounts") == nil)
    #expect(SyncChoice.selection(of: ["rawA", "rawC"], defaults) == ["rawA"])

    SyncChoice.save(["rawC"], defaults)
    let stored = defaults.dictionaryRepresentation().values.compactMap { $0 as? [String] }.flatMap { $0 }
    #expect(!stored.contains { $0.hasPrefix("raw") })
    SyncChoice.keep(["rawD"], defaults)
    #expect(SyncChoice.chosenAccountIDs(defaults) == nil)
    #expect(SyncChoice.selection(of: ["rawD"], defaults) == ["rawD"])
}


@Test func sidebarCategoryTabsKeepTheirPlaceInCompactWidth() {
    #expect(AppTab.category("groceries").overviewPath([]) == [CategoriesRoute(), CategoryRoute(key: "groceries")])
    #expect(AppTab.allCategories.overviewPath([CategoryRoute(key: "transport")]) == [CategoriesRoute(), CategoryRoute(key: "transport")])
    #expect(AppTab.upcoming.overviewPath([]) == nil)
}
