import Domain
import Foundation

/// What the widgets show, written by the app after each sync; widgets never open the database.
/// Amounts are left out of the file entirely while the user keeps them off.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public struct Category: Codable, Sendable, Equatable {
        public var key: String
        public var spentMinor: Int?
        /// Of the month's spending, in per mille; kept while amounts are off. nil in files from older builds.
        public var share: Int?

        public init(key: String, spentMinor: Int?, share: Int? = nil) {
            self.key = key
            self.spentMinor = spentMinor
            self.share = share
        }
    }

    public struct Payment: Codable, Sendable, Equatable {
        public var description: String
        public var categoryKey: String?
        public var day: Int
        public var amountMinor: Int?

        public init(description: String, categoryKey: String?, day: Int, amountMinor: Int?) {
            self.description = description
            self.categoryKey = categoryKey
            self.day = day
            self.amountMinor = amountMinor
        }
    }

    public var month: MonthKey
    public var syncedAt: Date?
    /// In hryvnias; nil while amounts are off.
    public var spentMinor: Int?
    /// Up to 5, most spent first.
    public var categories: [Category]
    public var nextPayment: Payment?

    public init(month: MonthKey, syncedAt: Date?, spentMinor: Int?, categories: [Category], nextPayment: Payment?) {
        self.month = month
        self.syncedAt = syncedAt
        self.spentMinor = spentMinor
        self.categories = categories
        self.nextPayment = nextPayment
    }

    public var showsAmounts: Bool { spentMinor != nil }

    /// The user's category names stay out of the file: each shows as its family ("family.lifestyle"), or as Other.
    public static func shownKey(_ key: String, families: [String: String]) -> String {
        guard CustomCategories.isCustom(key) else { return key }
        guard let family = families[key], family != "other", CustomCategories.families.contains(family) else { return "other" }
        return "family." + family
    }

    public static let appGroup = "group.dev.void-echo.zanachka"
    /// Off by default; lock screen widgets never show amounts either way.
    public static let amountsSettingKey = "zanachka.widgetAmounts"
    public static let widgetKind = "dev.void-echo.zanachka.month"

    public static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "widget-snapshot.json")
    }

    public static func load(from url: URL? = fileURL) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Readable after the first unlock, so lock screen widgets can load it. Kept out of iCloud Backup.
    public func save(to url: URL? = fileURL) throws {
        guard var url else { return }
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
            options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(self).write(to: url, options: options)
        // An atomic write replaces the file, so the flag is set after every save.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
