import Domain
import Foundation
import HomeWidgets
import Store

#if canImport(WidgetKit)
    import WidgetKit
#endif

enum WidgetSnapshotWriter {
    /// Built from the store, off the main actor, then handed to the widgets.
    static func write(store: Store, showsAmounts: Bool, showsUpcoming: Bool = true, now: Date = Date(), calendar: Calendar = .current) async {
        let snapshot = try? await store.perform { store in
            let month = MonthKey(now, calendar: calendar)
            return make(
                overview: try store.monthOverview(month, calendar: calendar),
                upcoming: try store.upcoming(month, today: now, calendar: calendar),
                syncedAt: try store.lastSynced(), showsAmounts: showsAmounts, showsUpcoming: showsUpcoming, today: now, calendar: calendar,
                customFamilies: Dictionary(try store.customCategories().map { ($0.key, $0.family) }, uniquingKeysWith: { a, _ in a }))
        }
        guard let snapshot, (try? snapshot.save()) != nil else { return }
        #if canImport(WidgetKit)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
        #endif
    }

    static func make(
        overview: MonthOverview, upcoming: UpcomingOverview, syncedAt: Date?, showsAmounts: Bool, showsUpcoming: Bool = true, today: Date,
        calendar: Calendar, customFamilies: [String: String] = [:]
    ) -> WidgetSnapshot {
        let day = calendar.component(.day, from: today)
        let next = (showsUpcoming ? upcoming.items : [])
            .filter { $0.status != .paid && $0.day >= day }
            .min { $0.day < $1.day }
        var byKey: [String: Int] = [:]
        for c in overview.categories where c.spentMinor > 0 {
            byKey[WidgetSnapshot.shownKey(c.key, families: customFamilies), default: 0] += c.spentMinor
        }
        let spending = byKey.map { (key: $0.key, spentMinor: $0.value) }
        let total = Double(spending.map(\.spentMinor).reduce(0, +))
        return WidgetSnapshot(
            month: overview.month, syncedAt: syncedAt,
            spentMinor: showsAmounts ? overview.spentMinor : nil,
            categories: spending
                .sorted { ($0.spentMinor, $1.key) > ($1.spentMinor, $0.key) }
                .prefix(5)
                .map {
                    WidgetSnapshot.Category(
                        key: $0.key, spentMinor: showsAmounts ? $0.spentMinor : nil,
                        share: Int((Double($0.spentMinor) / total * 1000).rounded()))
                },
            nextPayment: next.map {
                WidgetSnapshot.Payment(
                    description: $0.description, categoryKey: $0.categoryKey.map { WidgetSnapshot.shownKey($0, families: customFamilies) },
                    day: $0.day,
                    amountMinor: showsAmounts ? max($0.amountMinor - $0.paidMinor, 0) : nil)
            })
    }
}
