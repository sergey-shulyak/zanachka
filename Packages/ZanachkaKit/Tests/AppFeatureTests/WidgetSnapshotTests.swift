import Domain
import Foundation
import HomeWidgets
import Store
import Testing

@testable import AppFeature

private let now = Date(timeIntervalSince1970: 1_796_000_000)

private func snapshot(showsAmounts: Bool) throws -> (WidgetSnapshot, UpcomingOverview) {
    let store = try Store.sample(now: now)
    let month = MonthKey(now, calendar: .current)
    let upcoming = try store.upcoming(month, today: now)
    let made = WidgetSnapshotWriter.make(
        overview: try store.monthOverview(month), upcoming: upcoming, syncedAt: now, showsAmounts: showsAmounts,
        today: now, calendar: .current)
    return (made, upcoming)
}

@Test func amountsOffLeaveNoAmountInTheFile() throws {
    let (made, _) = try snapshot(showsAmounts: false)
    #expect(made.spentMinor == nil)
    #expect(!made.categories.isEmpty && made.categories.count <= 5)
    #expect(made.categories.allSatisfy { $0.spentMinor == nil })
    #expect(made.nextPayment?.amountMinor == nil)
    let json = String(decoding: try JSONEncoder().encode(made), as: UTF8.self)
    #expect(!json.contains("Minor"))
}

@Test func amountsOnCarryTheMonthTotal() throws {
    let (made, _) = try snapshot(showsAmounts: true)
    let overview = try Store.sample(now: now).monthOverview(MonthKey(now, calendar: .current))
    #expect(made.spentMinor == overview.spentMinor)
    #expect(made.categories.allSatisfy { $0.spentMinor != nil })
}

@Test func sharesStayWhileAmountsAreOff() throws {
    let (off, _) = try snapshot(showsAmounts: false)
    let (on, _) = try snapshot(showsAmounts: true)
    let overview = try Store.sample(now: now).monthOverview(MonthKey(now, calendar: .current))
    let spending = overview.categories.filter { $0.spentMinor > 0 }.sorted { $0.spentMinor > $1.spentMinor }
    #expect(off.categories.map(\.key) == spending.prefix(5).map(\.key))
    let total = Double(spending.map(\.spentMinor).reduce(0, +))
    #expect(off.categories.map(\.share) == spending.prefix(5).map { Int((Double($0.spentMinor) / total * 1000).rounded()) })
    #expect(on.categories.map(\.share) == off.categories.map(\.share))
}

@Test func olderSnapshotFilesStillLoad() throws {
    let (made, _) = try snapshot(showsAmounts: false)
    var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
    old["categories"] = [["key": "groceries"]]
    let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(decoded.categories.first?.share == nil && decoded.month == made.month)
}

@Test func nextPaymentIsTheEarliestUnpaidFromToday() throws {
    let (made, upcoming) = try snapshot(showsAmounts: false)
    let today = Calendar.current.component(.day, from: now)
    let open = upcoming.items.filter { $0.status != .paid && $0.day >= today }
    #expect(made.nextPayment?.day == open.map(\.day).min())
}

@Test func snapshotRoundTripsThroughTheFile() throws {
    let (made, _) = try snapshot(showsAmounts: true)
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try made.save(to: url)
    #expect(WidgetSnapshot.load(from: url) == made)
    #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}

@MainActor @Test func controlButtonOnlyMarksTheEntryAsPending() async throws {
    PendingActions.shared.addExpense = false
    _ = try await AddExpenseIntent().perform()
    #expect(PendingActions.shared.addExpense)
    PendingActions.shared.addExpense = false
}

@Test func theUsersCategoriesShowAsTheirFamilyWithoutTheirNames() throws {
    let store = try Store.inMemory()
    let coffee = try store.addCustomCategory(name: "Secret coffee", symbol: "cup.and.saucer.fill", family: "lifestyle")
    let bar = try store.addCustomCategory(name: "Secret bar", symbol: "wineglass.fill", family: "lifestyle")
    let misc = try store.addCustomCategory(name: "Secret misc", symbol: "star.fill", family: "other")
    try store.save(accounts: [Account(id: "a")])
    let rows: [(String, Int, String)] = [("1", -9_000, coffee.key), ("2", -8_000, bar.key), ("3", -100, misc.key), ("4", -200, "other")]
    try store.save(transactions: rows.map {
        BankTransaction(id: $0.0, accountID: "a", occurredAt: now, description: "Shop \($0.0)", amountMinor: $0.1, currency: "UAH")
    })
    for r in rows { try store.setCategory(r.2, for: r.0) }
    let month = MonthKey(now, calendar: .current)
    let families = Dictionary(uniqueKeysWithValues: try store.customCategories().map { ($0.key, $0.family) })
    let made = WidgetSnapshotWriter.make(
        overview: try store.monthOverview(month), upcoming: try store.upcoming(month, today: now), syncedAt: now, showsAmounts: true,
        today: now, calendar: .current, customFamilies: families)
    #expect(made.categories.map(\.key) == ["family.lifestyle", "other"])
    #expect(made.categories.map(\.spentMinor) == [17_000, 300])
    let json = String(decoding: try JSONEncoder().encode(made), as: UTF8.self)
    #expect(!json.contains("Secret") && !json.contains("custom."))
}

@Test func hiddenUpcomingPutsNoPaymentOnTheWidgets() throws {
    // Early in the month, so a payment is still ahead.
    let month = MonthKey(now, calendar: .current)
    let now = month.interval(in: .current).start.addingTimeInterval(36 * 3600)
    let store = try Store.sample(now: now)
    let upcoming = try store.upcoming(month, today: now)
    for shown in [true, false] {
        let made = WidgetSnapshotWriter.make(
            overview: try store.monthOverview(month), upcoming: upcoming, syncedAt: now, showsAmounts: true, showsUpcoming: shown,
            today: now, calendar: .current)
        #expect((made.nextPayment != nil) == shown)
    }
}
