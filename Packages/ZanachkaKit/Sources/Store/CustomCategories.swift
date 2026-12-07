import Domain
import Foundation
import SQLiteData

/// Which keys are categories here: the built-in ones and the user's, all of theirs spending.
struct CategoryKeys: Sendable {
    let custom: Set<String>

    init(_ categories: [CustomCategory]) { custom = Set(categories.map(\.key)) }

    var types: [String: Kind] {
        BuiltInCategory.types.merging(custom.map { ($0, .expense) }, uniquingKeysWith: { a, _ in a })
    }

    func isExpense(_ key: String) -> Bool { BuiltInCategory.types[key] == .expense || custom.contains(key) }

    /// A user's category deleted on another device, while this one still had rows in it: they go to Other, as the delete does.
    func resolve(_ key: String?) -> String? {
        guard let key, CustomCategories.isCustom(key), !custom.contains(key) else { return key }
        return "other"
    }
}

extension Store {
    /// Oldest first.
    public func customCategories() throws -> [CustomCategory] {
        try database.read { try CustomCategory.order { ($0.createdAt, $0.id) }.fetchAll($0) }
    }

    @discardableResult
    public func addCustomCategory(name: String, symbol: String, family: String, at date: Date = Date()) throws -> CustomCategory {
        let c = CustomCategory(
            id: StableID.hash("category\n\(UUID().uuidString)"), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            symbol: symbol, family: family, createdAt: date)
        try database.write { db in try CustomCategory.insert { c }.execute(db) }
        return c
    }

    /// The key stays, so rows, rules and decisions keep pointing at it.
    public func updateCustomCategory(_ id: String, name: String, symbol: String, family: String) throws {
        try database.write { db in
            guard var c = try CustomCategory.find(id).fetchOne(db) else { return }
            c.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            c.symbol = symbol
            c.family = family
            try CustomCategory.upsert { c }.execute(db)
        }
    }

    /// Its rows go to Other: payments get a decision on top of the current one, manual entries and "always" rules move,
    /// so rows a rule sorted stay in Other too. Apple Intelligence answers naming it and its budget are dropped.
    public func deleteCustomCategory(_ id: String, at date: Date = Date()) throws {
        let key = CustomCategories.key(id: id)
        try database.write { db in
            let touched = Set(try CategoryDecision.where { $0.categoryKey.eq(key) }.fetchAll(db).map(\.transactionID))
            let all = try CategoryDecision.where { $0.transactionID.in(Array(touched)) }.fetchAll(db)
            for (transactionID, rows) in Dictionary(grouping: all, by: \.transactionID) {
                guard let current = Self.current(rows), current.categoryKey == key else { continue }
                let d = CategoryDecision(
                    id: UUID().uuidString, transactionID: transactionID, categoryKey: "other", kind: current.kind,
                    replaces: Self.replacing(Self.heads(rows)), decidedAt: date)
                try CategoryDecision.insert { d }.execute(db)
            }
            try ManualEntry.where { $0.categoryKey.eq(key) }.update { $0.categoryKey = #bind("other") }.execute(db)
            try CategoryRule.where { $0.categoryKey.eq(key) }.update { $0.categoryKey = #bind("other") }.execute(db)
            try AISuggestion.where { $0.categoryKey.eq(key) }.delete().execute(db)
            try Budget.find(Budget.id(for: key)).delete().execute(db)
            try CustomCategory.find(id).delete().execute(db)
        }
    }
}
