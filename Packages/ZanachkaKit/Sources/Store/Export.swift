import CommonCrypto
import CryptoKit
import Domain
import Foundation
import SQLiteData

/// Everything that syncs, in the app's own format. The token, NBU rates, crypto prices and sync cursors stay out.
public struct ExportFile: Codable, Sendable, Equatable {
    public static let formatVersion = 1

    public var version = ExportFile.formatVersion
    public var exportedAt: Date
    public var accounts: [Account] = []
    public var transactions: [BankTransaction] = []
    public var categoryDecisions: [CategoryDecision] = []
    public var withdrawalMarks: [WithdrawalMark] = []
    public var categoryRules: [CategoryRule] = []
    public var holdings: [Holding] = []
    public var holdingValues: [HoldingValue] = []
    public var manualEntries: [ManualEntry] = []
    public var taxSettings: [TaxSetting]?
    public var taxPayments: [TaxPayment]?
    public var taxIncomes: [TaxIncome]?
    public var taxRecipients: [TaxRecipient]?
    public var taxProfiles: [TaxProfile]?
    public var taxPaymentQuarters: [TaxPaymentQuarter]?
    public var debts: [Debt]?
    public var debtRepayments: [DebtRepayment]?
    public var investments: [Investment]?
    public var investmentValues: [InvestmentValue]?
    public var customCategories: [CustomCategory]?
    public var budgets: [Budget]?
    public var recurringMarks: [RecurringMark]?
    public var reviewLaters: [ReviewLater]?
    /// From the web app: its row hash by transaction id, to match rows this device synced first.
    public var webHashes: [String: String]?
    /// From the web app: category and kind by transaction id, kept as they were.
    public var frozen: [String: Frozen]?
    /// From the web app: regex rules, which have no equivalent here.
    public var unconvertedRules: [String]?
    public var totals = Totals()

    public init(exportedAt: Date) { self.exportedAt = exportedAt }

    public struct Frozen: Codable, Sendable, Equatable {
        public var categoryKey: String?
        public var kind: String
        public init(categoryKey: String?, kind: String) {
            self.categoryKey = categoryKey
            self.kind = kind
        }
    }

    public struct Bucket: Codable, Sendable, Equatable {
        public var count = 0
        public var sumMinor = 0
        public init(count: Int = 0, sumMinor: Int = 0) {
            self.count = count
            self.sumMinor = sumMinor
        }
    }

    public struct Totals: Codable, Sendable, Equatable {
        /// By account id; manual entries by holding id.
        public var accounts: [String: Bucket] = [:]
        /// By "accountID yyyy-MM", Kyiv time.
        public var months: [String: Bucket] = [:]
        /// By "categoryKey currency"; rows without a decided category under an empty key.
        public var categories: [String: Bucket] = [:]
    }

    /// Totals of the file's own rows; a transaction's category is its current decision, else its frozen one.
    public func computedTotals() -> Totals {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let decided = Dictionary(grouping: categoryDecisions, by: \.transactionID).compactMapValues { Store.current($0) }
        let currencies = Dictionary(holdings.map { ($0.id, $0.currency) }, uniquingKeysWith: { a, _ in a })
        var t = Totals()
        func add(_ account: String, _ date: Date, _ amount: Int, _ currency: String, _ category: String?) {
            let c = calendar.dateComponents([.year, .month], from: date)
            let month = String(format: "%@ %04d-%02d", account, c.year ?? 0, c.month ?? 0)
            for (keyPath, key) in [(\Totals.accounts, account), (\Totals.months, month), (\Totals.categories, "\(category ?? "") \(currency)")] {
                t[keyPath: keyPath][key, default: Bucket()].count += 1
                t[keyPath: keyPath][key, default: Bucket()].sumMinor += amount
            }
        }
        for r in transactions {
            add(r.accountID, r.occurredAt, r.amountMinor, r.currency, decided[r.id]?.categoryKey ?? frozen?[r.id]?.categoryKey)
        }
        for e in manualEntries where e.kind != "transfer" {
            add(e.holdingID, e.occurredAt, e.kind == "income" ? e.amountMinor : -e.amountMinor, currencies[e.holdingID] ?? "UAH", e.categoryKey)
        }
        return t
    }

    // MARK: Encoding

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)))
        }
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ExportFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let d = try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) { return d }
            return try Date(text, strategy: .iso8601)
        }
        let file = try decoder.decode(ExportFile.self, from: data)
        guard file.version <= formatVersion else { throw TransferError.newerFormat }
        return file
    }
}

public enum TransferError: Error, Equatable {
    case newerFormat
    case wrongPassword
    case needsPassword
    case notAnExport
    /// The rows written do not add up to the file's totals; nothing was kept.
    case totalsMismatch
    /// These monobank accounts match nothing here by id or IBAN; the user picks for each.
    case needsAccountChoice([String])
}

// MARK: Password

/// Optional password on export: PBKDF2-SHA256 (CryptoKit has no password KDF) and AES-GCM.
public enum ExportSeal {
    public static let fileExtension = "zanachka"
    static let magic = Data("ZANACHKA1".utf8)
    static let rounds: UInt32 = 600_000

    public static func isSealed(_ data: Data) -> Bool { data.starts(with: magic) }

    /// A lost or mistyped password makes the file unreadable for good, so it is typed twice and not trivially short.
    public static func acceptable(_ password: String, confirm: String) -> Bool {
        password.count >= 8 && password == confirm
    }

    public static func seal(_ data: Data, password: String) throws -> Data {
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let box = try AES.GCM.seal(data, using: key(password, salt: salt))
        return magic + salt + box.combined!
    }

    public static func open(_ data: Data, password: String) throws -> Data {
        guard isSealed(data), data.count > magic.count + 16 else { throw TransferError.notAnExport }
        let salt = data.dropFirst(magic.count).prefix(16)
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(magic.count + 16))
            return try AES.GCM.open(box, using: key(password, salt: Data(salt)))
        } catch {
            throw TransferError.wrongPassword
        }
    }

    static func key(_ password: String, salt: Data) -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.utf8)
        salt.withUnsafeBytes { s in
            _ = pw.withUnsafeBufferPointer { p in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), p.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) }, pw.count,
                    s.bindMemory(to: UInt8.self).baseAddress, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                    &out, out.count)
            }
        }
        return SymmetricKey(data: out)
    }
}

// MARK: Store

extension Store {
    public func exportFile(at date: Date = Date()) throws -> ExportFile {
        var file = try database.read { db in
            var f = ExportFile(exportedAt: date)
            f.accounts = try Account.all.fetchAll(db)
            f.transactions = try BankTransaction.order { $0.occurredAt }.fetchAll(db)
            f.categoryDecisions = try CategoryDecision.all.fetchAll(db)
            f.withdrawalMarks = try WithdrawalMark.all.fetchAll(db)
            f.categoryRules = try CategoryRule.all.fetchAll(db)
            f.holdings = try Holding.all.fetchAll(db)
            f.holdingValues = try HoldingValue.all.fetchAll(db)
            f.manualEntries = try ManualEntry.order { $0.occurredAt }.fetchAll(db)
            f.taxSettings = try TaxSetting.all.fetchAll(db)
            f.taxPayments = try TaxPayment.order { $0.paidAt }.fetchAll(db)
            f.taxIncomes = try TaxIncome.order { $0.day }.fetchAll(db)
            f.taxRecipients = try TaxRecipient.all.fetchAll(db)
            f.taxProfiles = try TaxProfile.all.fetchAll(db)
            f.taxPaymentQuarters = try TaxPaymentQuarter.all.fetchAll(db)
            f.debts = try Debt.order { $0.createdAt }.fetchAll(db)
            f.debtRepayments = try DebtRepayment.order { $0.paidAt }.fetchAll(db)
            f.investments = try Investment.order { $0.createdAt }.fetchAll(db)
            f.investmentValues = try InvestmentValue.order { $0.recordedAt }.fetchAll(db)
            f.customCategories = try CustomCategory.order { ($0.createdAt, $0.id) }.fetchAll(db)
            f.budgets = try Budget.order { $0.categoryKey }.fetchAll(db)
            f.recurringMarks = try RecurringMark.order { $0.id }.fetchAll(db)
            f.reviewLaters = try ReviewLater.order { $0.id }.fetchAll(db)
            return f
        }
        file.totals = file.computedTotals()
        return file
    }

    /// Bank and manual rows as classified on this device, oldest first. The user's categories go by name, their keys mean nothing outside.
    public func exportCSV() throws -> String {
        let names = Dictionary(try customCategories().map { ($0.key, $0.name) }, uniquingKeysWith: { a, _ in a })
        let accounts = Dictionary(try self.accounts().map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let holdings = Dictionary(try database.read { try Holding.all.fetchAll($0) }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let txns = Dictionary(try transactions().map { ($0.id, $0.accountID) }, uniquingKeysWith: { a, _ in a })
        let date = Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "Europe/Kyiv")!).year().month().day().time(includingFractionalSeconds: false)
        var lines = ["date,account,description,amount,currency,category,kind"]
        for c in try classifiedRows().sorted(by: { $0.occurredAt < $1.occurredAt }) {
            let r = c.row
            let account = r.isManual ? r.holdingID.flatMap { holdings[$0] } : txns[r.id].flatMap { accounts[$0] }
            let fields = [
                r.occurredAt.formatted(date), Self.csvText(account ?? ""), Self.csvText(r.description),
                Self.decimal(r.amountMinor, r.currency), r.currency, Self.csvText(r.categoryKey.map { names[$0] ?? $0 } ?? ""), Self.csvText(r.kind.rawValue),
            ]
            lines.append(fields.map(Self.csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    static func decimal(_ minor: Int, _ currency: String) -> String {
        "\(Money(minor: minor, currency: currency).decimal)"
    }

    /// Descriptions can be written by whoever sent the money; a leading `'` keeps spreadsheets from running them as formulas.
    static func csvText(_ text: String) -> String {
        guard let first = text.first, "=+-@\t\r".contains(first) else { return text }
        return "'" + text
    }

    static func csvField(_ text: String) -> String {
        guard text.contains(where: { ",\"\n\r".contains($0) }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
