import CryptoKit
import Foundation
import SQLiteData
import Store

public struct ImportReport: Sendable, Equatable {
    public var added = 0
    public var matched = 0
    public var unconvertedRules = 0
    /// Matched rows whose amount or text here differs from the file, e.g. a hold that settled; kept as they are here.
    public var changed = 0

    public init(added: Int = 0, matched: Int = 0, unconvertedRules: Int = 0, changed: Int = 0) {
        self.added = added
        self.matched = matched
        self.unconvertedRules = unconvertedRules
        self.changed = changed
    }
}

extension Store {
    /// monobank accounts in the file that match nothing here by id or IBAN while some here match nothing in the file;
    /// the user picks for each.
    public func unmatchedAccounts(in file: ExportFile) throws -> [Account] {
        try database.read { Self.unmatched(file, local: try Account.all.fetchAll($0)) }
    }

    static func unmatched(_ file: ExportFile, local: [Account]) -> [Account] {
        let claimed = Set(file.accounts.compactMap { match($0, in: local) })
        guard local.contains(where: { $0.bank == "monobank" && !claimed.contains($0.id) }) else { return [] }
        return file.accounts.filter { $0.bank == "monobank" && match($0, in: local) == nil }
    }

    /// Adds the file's rows in one transaction and checks them against its totals; on a mismatch nothing is kept.
    /// Rows already here are left as they are, so running it twice adds nothing.
    /// `choices` maps an unmatched account's id to a local account, or to nil to add it as is.
    public func importFile(_ file: ExportFile, choices: [String: String?] = [:]) throws -> ImportReport {
        guard file.version <= ExportFile.formatVersion else { throw TransferError.newerFormat }
        return try database.write { db in
            var report = ImportReport(unconvertedRules: file.unconvertedRules?.count ?? 0)
            let local = try Account.all.fetchAll(db)

            let ask = Set(Self.unmatched(file, local: local).map(\.id))
            var accountMap: [String: String] = [:]
            var missing: [String] = []
            for a in file.accounts {
                if let id = Self.match(a, in: local) {
                    accountMap[a.id] = id
                } else if a.bank != "monobank" || !ask.contains(a.id) && choices[a.id] == nil {
                    var manual = a
                    if a.bank != "monobank" { manual.kind = "manual" }
                    try Account.insert { manual }.execute(db)
                    accountMap[a.id] = a.id
                } else if let choice = choices[a.id] {
                    if let choice { accountMap[a.id] = choice } else {
                        try Account.insert { a }.execute(db)
                        accountMap[a.id] = a.id
                    }
                } else {
                    missing.append(a.id)
                }
            }
            if !missing.isEmpty { throw TransferError.needsAccountChoice(missing) }

            // Bank id first, then the web app's hash of minute, amount and text within the account.
            // Each local row matches one file row, so identical payments stay as many as the file has.
            let fileIDs = file.transactions.map(\.id)
            let existing = Set(try BankTransaction.where { $0.id.in(fileIDs) }.fetchAll(db).map(\.id))
            var byHash: [String: [String]] = [:]
            if let hashes = file.webHashes, !hashes.isEmpty {
                let accounts = Array(Set(accountMap.values))
                let candidates = try BankTransaction.where { $0.accountID.in(accounts) }.order { $0.id }.fetchAll(db)
                for t in candidates where !existing.contains(t.id) {
                    byHash["\(t.accountID) \(Self.webHash(t))", default: []].append(t.id)
                }
            }
            var txnMap: [String: String] = [:]
            var added: Set<String> = []
            for t in file.transactions {
                let account = accountMap[t.accountID] ?? t.accountID
                let key = file.webHashes?[t.id].map { "\(account) \($0)" }
                if existing.contains(t.id) {
                    txnMap[t.id] = t.id
                    report.matched += 1
                } else if let key, let id = byHash[key]?.first {
                    byHash[key]?.removeFirst()
                    txnMap[t.id] = id
                    report.matched += 1
                } else {
                    var row = t
                    row.accountID = account
                    try BankTransaction.insert { row }.execute(db)
                    txnMap[t.id] = t.id
                    added.insert(t.id)
                    report.added += 1
                }
            }

            let decisionIDs = Set(try CategoryDecision.where { $0.id.in(file.categoryDecisions.map(\.id)) }.fetchAll(db).map(\.id))
            for d in file.categoryDecisions where !decisionIDs.contains(d.id) {
                var row = d
                row.transactionID = txnMap[d.transactionID] ?? d.transactionID
                try CategoryDecision.insert { row }.execute(db)
            }
            // Web categories are kept as decided, on top of whatever this device decided.
            let decidedInFile = Set(file.categoryDecisions.map(\.transactionID))
            var frozenIDs: [(fileID: String, id: String)] = []
            for (fileID, f) in file.frozen ?? [:] where !decidedInFile.contains(fileID) {
                let id = Self.frozenDecisionID(fileID)
                frozenIDs.append((fileID, id))
                let txn = txnMap[fileID] ?? fileID
                let rows = try CategoryDecision.where { $0.transactionID.eq(txn) }.fetchAll(db)
                guard !rows.contains(where: { $0.id == id }) else { continue }
                let d = CategoryDecision(
                    id: id, transactionID: txn, categoryKey: f.categoryKey, kind: f.kind,
                    replaces: Self.replacing(Self.heads(rows)), decidedAt: file.exportedAt)
                try CategoryDecision.insert { d }.execute(db)
            }

            let markIDs = Set(try WithdrawalMark.where { $0.id.in(file.withdrawalMarks.map(\.id)) }.fetchAll(db).map(\.id))
            for m in file.withdrawalMarks where !markIDs.contains(m.id) {
                var row = m
                row.transactionID = txnMap[m.transactionID] ?? m.transactionID
                try WithdrawalMark.insert { row }.execute(db)
            }
            let ruleIDs = Set(try CategoryRule.where { $0.id.in(file.categoryRules.map(\.id)) }.fetchAll(db).map(\.id))
            for r in file.categoryRules where !ruleIDs.contains(r.id) { try CategoryRule.insert { r }.execute(db) }
            let holdingIDs = Set(try Holding.where { $0.id.in(file.holdings.map(\.id)) }.fetchAll(db).map(\.id))
            for h in file.holdings where !holdingIDs.contains(h.id) { try Holding.insert { h }.execute(db) }
            let valueIDs = Set(try HoldingValue.where { $0.id.in(file.holdingValues.map(\.id)) }.fetchAll(db).map(\.id))
            for v in file.holdingValues where !valueIDs.contains(v.id) { try HoldingValue.insert { v }.execute(db) }
            let categories = file.customCategories ?? []
            let categoryIDs = Set(try CustomCategory.where { $0.id.in(categories.map(\.id)) }.fetchAll(db).map(\.id))
            for c in categories where !categoryIDs.contains(c.id) { try CustomCategory.insert { c }.execute(db) }
            let budgets = file.budgets ?? []
            let budgetIDs = Set(try Budget.where { $0.id.in(budgets.map(\.id)) }.fetchAll(db).map(\.id))
            for b in budgets where !budgetIDs.contains(b.id) { try Budget.insert { b }.execute(db) }
            let recurring = file.recurringMarks ?? []
            let recurringIDs = Set(try RecurringMark.where { $0.id.in(recurring.map(\.id)) }.fetchAll(db).map(\.id))
            for m in recurring where !recurringIDs.contains(m.id) { try RecurringMark.insert { m }.execute(db) }
            let laters = file.reviewLaters ?? []
            let laterIDs = Set(try ReviewLater.where { $0.id.in(laters.map(\.id)) }.fetchAll(db).map(\.id))
            for l in laters where !laterIDs.contains(l.id) {
                var row = l
                row.transactionID = txnMap[l.transactionID] ?? l.transactionID
                try ReviewLater.insert { row }.execute(db)
            }
            let debts = file.debts ?? []
            let debtIDs = Set(try Debt.where { $0.id.in(debts.map(\.id)) }.fetchAll(db).map(\.id))
            for d in debts where !debtIDs.contains(d.id) { try Debt.insert { d }.execute(db) }
            let repayments = file.debtRepayments ?? []
            let repaymentIDs = Set(try DebtRepayment.where { $0.id.in(repayments.map(\.id)) }.fetchAll(db).map(\.id))
            for r in repayments where !repaymentIDs.contains(r.id) {
                var row = r
                row.transactionID = r.transactionID.map { txnMap[$0] ?? $0 }
                try DebtRepayment.insert { row }.execute(db)
            }
            let investments = file.investments ?? []
            let investmentIDs = Set(try Investment.where { $0.id.in(investments.map(\.id)) }.fetchAll(db).map(\.id))
            for i in investments where !investmentIDs.contains(i.id) { try Investment.insert { i }.execute(db) }
            let investmentValues = file.investmentValues ?? []
            let investmentValueIDs = Set(try InvestmentValue.where { $0.id.in(investmentValues.map(\.id)) }.fetchAll(db).map(\.id))
            for v in investmentValues where !investmentValueIDs.contains(v.id) { try InvestmentValue.insert { v }.execute(db) }
            let taxSettings = file.taxSettings ?? []
            let taxSettingIDs = Set(try TaxSetting.where { $0.id.in(taxSettings.map(\.id)) }.fetchAll(db).map(\.id))
            for s in taxSettings where !taxSettingIDs.contains(s.id) { try TaxSetting.insert { s }.execute(db) }
            let taxPayments = file.taxPayments ?? []
            let taxPaymentIDs = Set(try TaxPayment.where { $0.id.in(taxPayments.map(\.id)) }.fetchAll(db).map(\.id))
            for p in taxPayments where !taxPaymentIDs.contains(p.id) { try TaxPayment.insert { p }.execute(db) }
            let taxIncomes = file.taxIncomes ?? []
            let taxIncomeIDs = Set(try TaxIncome.where { $0.id.in(taxIncomes.map(\.id)) }.fetchAll(db).map(\.id))
            for i in taxIncomes where !taxIncomeIDs.contains(i.id) { try TaxIncome.insert { i }.execute(db) }
            let taxRecipients = file.taxRecipients ?? []
            let taxRecipientIDs = Set(try TaxRecipient.where { $0.id.in(taxRecipients.map(\.id)) }.fetchAll(db).map(\.id))
            for r in taxRecipients where !taxRecipientIDs.contains(r.id) { try TaxRecipient.insert { r }.execute(db) }
            let taxProfiles = file.taxProfiles ?? []
            let taxProfileIDs = Set(try TaxProfile.where { $0.id.in(taxProfiles.map(\.id)) }.fetchAll(db).map(\.id))
            for p in taxProfiles where !taxProfileIDs.contains(p.id) { try TaxProfile.insert { p }.execute(db) }
            let quarters = file.taxPaymentQuarters ?? []
            let quarterIDs = Set(try TaxPaymentQuarter.where { $0.id.in(quarters.map(\.id)) }.fetchAll(db).map(\.id))
            for q in quarters where !quarterIDs.contains(q.id) {
                var row = q
                row.transactionID = txnMap[q.transactionID] ?? q.transactionID
                try TaxPaymentQuarter.insert { row }.execute(db)
            }
            let entryIDs = Set(try ManualEntry.where { $0.id.in(file.manualEntries.map(\.id)) }.fetchAll(db).map(\.id))
            for e in file.manualEntries where !entryIDs.contains(e.id) { try ManualEntry.insert { e }.execute(db) }

            // Read back once per file row, under its own ids; only the file's own decisions count, so later ones made here do not.
            // Rows that matched one already here were not written, so they count with the file's values.
            let stored = Dictionary(
                uniqueKeysWithValues: try BankTransaction.where { $0.id.in(Array(Set(txnMap.values))) }.fetchAll(db).map { ($0.id, $0) })
            var check = ExportFile(exportedAt: file.exportedAt)
            check.transactions = file.transactions.compactMap { f in
                guard let t = txnMap[f.id].flatMap({ stored[$0] }) else { return nil }
                guard added.contains(f.id) else {
                    if t.amountMinor != f.amountMinor || t.description != f.description { report.changed += 1 }
                    return f
                }
                return BankTransaction(
                    id: f.id, accountID: f.accountID, occurredAt: t.occurredAt,
                    description: t.description, amountMinor: t.amountMinor, currency: t.currency)
            }
            var owner = Dictionary(file.categoryDecisions.map { ($0.id, $0.transactionID) }, uniquingKeysWith: { a, _ in a })
            for (fileID, id) in frozenIDs { owner[id] = fileID }
            check.categoryDecisions = try CategoryDecision.where { $0.id.in(Array(owner.keys)) }.fetchAll(db).map { d in
                var row = d
                row.transactionID = owner[d.id] ?? d.transactionID
                return row
            }
            check.holdings = try Holding.where { $0.id.in(file.holdings.map(\.id)) }.fetchAll(db)
            check.manualEntries = try ManualEntry.where { $0.id.in(file.manualEntries.map(\.id)) }.fetchAll(db)
            guard check.computedTotals() == file.totals else { throw TransferError.totalsMismatch }
            return report
        }
    }

    static func match(_ account: Account, in local: [Account]) -> String? {
        if local.contains(where: { $0.id == account.id }) { return account.id }
        guard let iban = account.iban else { return nil }
        return local.first { $0.iban == iban }?.id
    }

    /// The web app's `dedupeKey`: SHA-1 of the UTC minute, the amount and the text.
    static func webHash(_ t: BankTransaction) -> String {
        let minute = t.occurredAt.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).prefix(16)
        let text = "\(minute)|\(t.amountMinor)|\(t.description)"
        return Insecure.SHA1.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func frozenDecisionID(_ transactionID: String) -> String { StableID.hash("frozen\n\(transactionID)") }
}
