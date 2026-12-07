import Domain
import Foundation
import SQLiteData

public struct TaxYear: Sendable, Equatable {
    public struct Payment: Sendable, Equatable, Identifiable {
        public var id: String
        public var type: Taxes.TaxType
        public var quarter: String
        public var amountMinor: Int
        public var paidAt: Date
        /// Set for a FOP card row; nil for one typed by hand.
        public var transactionID: String?
    }

    public var year: Int
    public var setting: Taxes.Setting
    public var incomes: [TaxIncome]
    public var payments: [Payment]
    public var quarters: [Taxes.Quarter]
    public var deadlines: [Taxes.Deadlines]
    public var recipients: [Taxes.TaxType: TaxRecipient]
    public var rnokpp: String
}

extension Store {
    /// Typed income, FOP UAH card payments to a saved recipient IBAN, and typed payments, for the year.
    public func taxYear(_ year: Int) throws -> TaxYear {
        let prefix = "\(year)-"
        return try database.read { db in
            let saved = try TaxSetting.find("\(year)").fetchOne(db)
            let setting = saved.map { Taxes.Setting(epRate: $0.epRate, vzRate: $0.vzRate, esvMonthlyMinor: $0.esvMonthlyMinor) } ?? .defaults
            let incomes = try TaxIncome.where { $0.day.like("\(prefix)%") }.order { $0.day }.fetchAll(db)
            let recipients = Dictionary(
                try TaxRecipient.all.fetchAll(db).compactMap { r in Taxes.TaxType(rawValue: r.id).map { ($0, r) } },
                uniquingKeysWith: { a, _ in a })
            // In tax order, so a shared IBAN (e.g. synced from an older version) always counts as the same tax.
            let byIBAN = Dictionary(
                Taxes.TaxType.allCases.compactMap { type in
                    recipients[type].flatMap { $0.iban.isEmpty ? nil : (Taxes.normalizedIBAN($0.iban), type) }
                },
                uniquingKeysWith: { a, _ in a })
            let moved = Dictionary(try TaxPaymentQuarter.all.fetchAll(db).map { ($0.transactionID, $0.quarter) }, uniquingKeysWith: { a, _ in a })
            let fopUAH = try Account.where { $0.title.eq("fop") && $0.currency.eq("UAH") }.fetchAll(db).map(\.id)
            let bank: [TaxYear.Payment] = try BankTransaction
                .where { $0.accountID.in(fopUAH) && $0.amountMinor < 0 && $0.counterIban.isNot(nil) }
                .fetchAll(db)
                .compactMap { t in
                    guard let iban = t.counterIban, let type = byIBAN[Taxes.normalizedIBAN(iban)] else { return nil }
                    let quarter = moved[t.id] ?? Taxes.quarterBefore(FX.nbuDate(t.occurredAt))
                    return TaxYear.Payment(id: t.id, type: type, quarter: quarter, amountMinor: -t.amountMinor, paidAt: t.occurredAt, transactionID: t.id)
                }
            let typed: [TaxYear.Payment] = try TaxPayment.all.fetchAll(db).compactMap { p in
                Taxes.TaxType(rawValue: p.type).map {
                    TaxYear.Payment(id: p.id, type: $0, quarter: p.quarter, amountMinor: p.amountMinor, paidAt: p.paidAt, transactionID: nil)
                }
            }
            let payments = (bank + typed).filter { $0.quarter.hasPrefix(prefix) }.sorted { $0.paidAt < $1.paidAt }
            return TaxYear(
                year: year, setting: setting, incomes: incomes, payments: payments,
                quarters: Taxes.quarters(
                    year: year,
                    receipts: incomes.map { Taxes.Receipt(date: $0.day, uahMinor: $0.uahMinor) },
                    setting: setting,
                    payments: payments.map { Taxes.Payment(quarter: $0.quarter, type: $0.type, amountMinor: $0.amountMinor) }),
                deadlines: Taxes.deadlines(year: year),
                recipients: recipients,
                rnokpp: try TaxProfile.find("me").fetchOne(db)?.rnokpp ?? "")
        }
    }

    public func saveTaxSetting(_ setting: Taxes.Setting, year: Int) throws {
        let row = TaxSetting(id: "\(year)", epRate: setting.epRate, vzRate: setting.vzRate, esvMonthlyMinor: setting.esvMonthlyMinor)
        try database.write { db in try TaxSetting.upsert { row }.execute(db) }
    }

    /// Adds income, or replaces the one with the same id after an edit.
    @discardableResult
    public func saveTaxIncome(
        id: String = UUID().uuidString, day: String, amountMinor: Int, currency: String, rate: Double
    ) throws -> TaxIncome {
        let row = TaxIncome(
            id: id, day: day, amountMinor: amountMinor, currency: currency, rate: rate,
            uahMinor: FX.convert(amountMinor, from: currency, to: "UAH") { _ in rate } ?? 0)
        try database.write { db in try TaxIncome.upsert { row }.execute(db) }
        return row
    }

    public func deleteTaxIncome(_ id: String) throws {
        try database.write { db in try TaxIncome.where { $0.id.eq(id) }.delete().execute(db) }
    }

    public func saveTaxRecipient(_ recipient: TaxRecipient, rnokpp: String) throws {
        try database.write { db in
            try TaxRecipient.upsert { recipient }.execute(db)
            try TaxProfile.upsert { TaxProfile(id: "me", rnokpp: rnokpp) }.execute(db)
        }
    }

    @discardableResult
    public func addTaxPayment(quarter: String, type: Taxes.TaxType, amountMinor: Int, paidAt: Date) throws -> TaxPayment {
        let p = TaxPayment(id: UUID().uuidString, quarter: quarter, type: type.rawValue, amountMinor: amountMinor, paidAt: paidAt)
        try database.write { db in try TaxPayment.insert { p }.execute(db) }
        return p
    }

    public func deleteTaxPayment(_ id: String) throws {
        try database.write { db in try TaxPayment.where { $0.id.eq(id) }.delete().execute(db) }
    }

    /// Counts a FOP card payment for another quarter, e.g. one paid ahead.
    public func moveTaxPayment(transactionID: String, to quarter: String) throws {
        let row = TaxPaymentQuarter(id: StableID.hash("taxQuarter\n\(transactionID)"), transactionID: transactionID, quarter: quarter)
        try database.write { db in try TaxPaymentQuarter.upsert { row }.execute(db) }
    }
}
