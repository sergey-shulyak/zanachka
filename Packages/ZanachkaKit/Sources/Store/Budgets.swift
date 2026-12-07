import Domain
import Foundation
import SQLiteData

extension Store {
    /// Budgets of categories that exist here, the total's included; one of a category deleted on another device is left out.
    public func budgets() throws -> [Budget] {
        try database.read { db in
            let custom = CategoryKeys(try CustomCategory.all.fetchAll(db))
            return try Budget.order { $0.categoryKey }.fetchAll(db).filter { b in
                b.amountMinor > 0 && (b.categoryKey == Budget.total || custom.isExpense(b.categoryKey))
            }
        }
    }

    /// Hryvnias per month for a spending category, or for all spending when `categoryKey` is nil; nil or 0 removes it.
    public func setBudget(_ amountMinor: Int?, for categoryKey: String?, at date: Date = Date()) throws {
        let key = categoryKey ?? Budget.total
        let id = Budget.id(for: key)
        try database.write { db in
            guard let amountMinor, amountMinor > 0 else {
                try Budget.find(id).delete().execute(db)
                return
            }
            let b = Budget(id: id, categoryKey: key, amountMinor: amountMinor, currency: "UAH", updatedAt: date)
            try Budget.upsert { b }.execute(db)
        }
    }

    /// Budget amounts by category key; the total's under `Budget.total`.
    func budgetAmounts() throws -> [String: Int] {
        Dictionary(try budgets().map { ($0.categoryKey, $0.amountMinor) }, uniquingKeysWith: { a, _ in a })
    }
}
