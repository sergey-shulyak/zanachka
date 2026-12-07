import Domain
import Foundation
import SQLiteData

/// One merchant with open review rows, for a single question to the model.
public struct ReviewMerchant: Sendable, Equatable {
    public var description: String
    public var mcc: Int?
    /// Its open review rows, newest first.
    public var rowIDs: [String]
}

extension Store {
    /// Merchants of every open review row in any month, newest first, leaving out those the user's memory covers.
    public func merchantsToSuggest() throws -> [ReviewMerchant] {
        var order: [String] = []
        var merchants: [String: ReviewMerchant] = [:]
        for r in try classifiedRows().sorted(by: { $0.occurredAt > $1.occurredAt })
        where r.needsReview && r.kind == .expense && !r.row.isManual && r.remembered == nil {
            let key = Self.merchantKey(r.row.description, mcc: r.mcc)
            if merchants[key] == nil {
                order.append(key)
                merchants[key] = ReviewMerchant(description: r.row.description, mcc: r.mcc, rowIDs: [])
            }
            merchants[key]?.rowIDs.append(r.row.id)
        }
        return order.compactMap { merchants[$0] }
    }

    public func aiSuggestions() throws -> [AISuggestion] {
        try database.read { try AISuggestion.all.fetchAll($0) }
    }

    public func saveSuggestions(_ suggestions: [AISuggestion]) throws {
        try database.write { db in
            for s in suggestions { try AISuggestion.upsert { s }.execute(db) }
        }
    }

    /// Apple Intelligence turned off: nothing it proposed stays.
    public func clearSuggestions() throws {
        try database.write { try AISuggestion.delete().execute($0) }
    }

    /// The user's latest category per merchant, newest first: examples for the model, kept on this device.
    public func recentChoices(limit: Int = 20) throws -> [(merchant: String, categoryKey: String)] {
        let (txns, decisions, categories) = try database.read { db in
            (try BankTransaction.all.fetchAll(db), try CategoryDecision.all.fetchAll(db), try CustomCategory.all.fetchAll(db))
        }
        let keys = CategoryKeys(categories)
        let latest = Dictionary(grouping: decisions, by: \.transactionID).compactMapValues { Self.current($0) }
        var seen: Set<String> = []
        return txns.compactMap { t -> (merchant: String, categoryKey: String, at: Date)? in
            guard t.amountMinor < 0, let d = latest[t.id], d.kind == nil, let key = d.categoryKey, keys.isExpense(key)
            else { return nil }
            return (t.description.trimmingCharacters(in: .whitespacesAndNewlines), key, d.decidedAt)
        }
        .sorted { $0.at > $1.at }
        .filter { !$0.merchant.isEmpty && seen.insert($0.merchant.lowercased()).inserted }
        .prefix(limit)
        .map { ($0.merchant, $0.categoryKey) }
    }
}
