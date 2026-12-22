import CryptoKit
import Domain
import Foundation
import SQLiteData

// Bank facts: rewritten by every sync, never edited by the user.

@Table
public struct Account: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var bank = "monobank"
    /// card, jar or manual
    public var kind = "card"
    public var title = ""
    public var currency = "UAH"
    public var iban: String?
    /// Comma-separated masked card numbers, for transfer detection.
    public var maskedPans = ""
    public var balanceMinor = 0
    /// The bank's credit line, included in `balanceMinor`; own money is the difference.
    public var creditLimitMinor = 0

    public init(id: String, bank: String = "monobank", kind: String = "card", title: String = "", currency: String = "UAH",
                iban: String? = nil, maskedPans: String = "", balanceMinor: Int = 0, creditLimitMinor: Int = 0) {
        self.id = id
        self.bank = bank
        self.kind = kind
        self.title = title
        self.currency = currency
        self.iban = iban
        self.maskedPans = maskedPans
        self.balanceMinor = balanceMinor
        self.creditLimitMinor = creditLimitMinor
    }
}

extension Account {
    /// Exports from before credit limits have no such key.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id), bank: try c.decode(String.self, forKey: .bank),
            kind: try c.decode(String.self, forKey: .kind), title: try c.decode(String.self, forKey: .title),
            currency: try c.decode(String.self, forKey: .currency), iban: try c.decodeIfPresent(String.self, forKey: .iban),
            maskedPans: try c.decode(String.self, forKey: .maskedPans), balanceMinor: try c.decode(Int.self, forKey: .balanceMinor),
            creditLimitMinor: try c.decodeIfPresent(Int.self, forKey: .creditLimitMinor) ?? 0)
    }
}

@Table
public struct BankTransaction: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var accountID = ""
    public var occurredAt = Date(timeIntervalSince1970: 0)
    public var description = ""
    public var counterparty: String?
    public var counterIban: String?
    public var mcc: Int?
    public var amountMinor = 0
    public var currency = "UAH"
    public var opAmountMinor: Int?
    public var opCurrency: String?
    public var isHold = false

    public init(id: String, accountID: String, occurredAt: Date, description: String, counterparty: String? = nil,
                counterIban: String? = nil, mcc: Int? = nil, amountMinor: Int, currency: String,
                opAmountMinor: Int? = nil, opCurrency: String? = nil, isHold: Bool = false) {
        self.id = id
        self.accountID = accountID
        self.occurredAt = occurredAt
        self.description = description
        self.counterparty = counterparty
        self.counterIban = counterIban
        self.mcc = mcc
        self.amountMinor = amountMinor
        self.currency = currency
        self.opAmountMinor = opAmountMinor
        self.opCurrency = opCurrency
        self.isHold = isHold
    }
}

// User decisions: append-only rows, so two devices editing offline never overwrite each other.
// `replaces` lists, comma-separated, the decisions the device saw as current; more than one decision
// that no other replaces is a conflict, and the user's next decision replaces them all.

@Table
public struct CategoryDecision: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var transactionID = ""
    public var categoryKey: String?
    /// A Kind raw value, e.g. transfer; nil keeps the computed kind.
    public var kind: String?
    public var replaces: String?
    public var decidedAt = Date(timeIntervalSince1970: 0)

    package init(
        id: String, transactionID: String = "", categoryKey: String? = nil, kind: String? = nil, replaces: String? = nil,
        decidedAt: Date = Date(timeIntervalSince1970: 0)
    ) {
        self.id = id
        self.transactionID = transactionID
        self.categoryKey = categoryKey
        self.kind = kind
        self.replaces = replaces
        self.decidedAt = decidedAt
    }
}

@Table
public struct WithdrawalMark: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var transactionID = ""
    /// With no holding and no investment, the mark is removed.
    public var holdingID: String?
    /// The investment the row was put into; a row is in a holding or an investment, never both.
    public var investmentID: String?
    /// What the holding received, in its minor units, as the user typed it; nil converts at the NBU rate of the day.
    public var amountMinor: Int?
    public var replaces: String?
    public var decidedAt = Date(timeIntervalSince1970: 0)
}

@Table
public struct CategoryRule: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var merchant = ""
    /// in or out
    public var sign = "out"
    public var categoryKey = ""
    public var createdAt = Date(timeIntervalSince1970: 0)
}

@Table
public struct Holding: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var name = ""
    /// A currency code or a coin, e.g. USD or BTC.
    public var currency = "UAH"
    public var createdAt = Date(timeIntervalSince1970: 0)
    /// cash or card.
    public var kind = "cash"
    /// A card's credit line, included in its typed balance.
    public var creditLimitMinor = 0
}

extension Holding {
    /// Exports from before cards have no kind; they were all cash.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
            currency: try c.decode(String.self, forKey: .currency), createdAt: try c.decode(Date.self, forKey: .createdAt),
            kind: try c.decodeIfPresent(String.self, forKey: .kind) ?? "cash",
            creditLimitMinor: try c.decodeIfPresent(Int.self, forKey: .creditLimitMinor) ?? 0)
    }
}

@Table
public struct HoldingValue: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var holdingID = ""
    public var amountMinor = 0
    public var recordedAt = Date(timeIntervalSince1970: 0)
}

@Table
public struct ManualEntry: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var holdingID = ""
    public var occurredAt = Date(timeIntervalSince1970: 0)
    public var description = ""
    /// Always positive: spent or sent from the holding, received into it for income, moved to `toHoldingID` for a transfer.
    public var amountMinor = 0
    public var categoryKey: String?
    /// expense, income or transfer.
    public var kind = "expense"
    /// A transfer's destination.
    public var toHoldingID: String?
    /// When it was typed, so a backdated entry still counts after a later typed value.
    public var createdAt: Date?
}

extension ManualEntry {
    /// Exports and iCloud rows from before income and transfers have no kind; they were all expenses.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id), holdingID: try c.decode(String.self, forKey: .holdingID),
            occurredAt: try c.decode(Date.self, forKey: .occurredAt), description: try c.decode(String.self, forKey: .description),
            amountMinor: try c.decode(Int.self, forKey: .amountMinor), categoryKey: try c.decodeIfPresent(String.self, forKey: .categoryKey),
            kind: try c.decodeIfPresent(String.self, forKey: .kind) ?? "expense",
            toHoldingID: try c.decodeIfPresent(String.self, forKey: .toHoldingID), createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt))
    }
}

/// ФОП tax rates for one year; the id is the year, so devices edit the same row.
@Table
public struct TaxSetting: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var epRate = 0.05
    public var vzRate = 0.01
    public var esvMonthlyMinor = 0
}

/// A tax payment typed by hand, e.g. from another bank; FOP card payments come from the bank rows.
@Table
public struct TaxPayment: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    /// yyyy-Qn
    public var quarter = ""
    /// A Taxes.TaxType raw value.
    public var type = ""
    public var amountMinor = 0
    public var paidAt = Date(timeIntervalSince1970: 0)
}

/// FOP income typed by hand: it arrives on any platform, so no bank row exists for it.
/// The NBU rate of its day is stored with it, so other devices never fetch it again.
@Table
public struct TaxIncome: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    /// yyyy-MM-dd, Kyiv.
    public var day = ""
    public var amountMinor = 0
    public var currency = "UAH"
    public var rate = 1.0
    public var uahMinor = 0
}

/// Where one tax is paid; the id is a Taxes.TaxType raw value.
@Table
public struct TaxRecipient: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var name = ""
    public var iban = ""
    public var edrpou = ""
    /// With {rnokpp}, {quarter} and {year}.
    public var purpose = ""

    public init(id: String, name: String = "", iban: String = "", edrpou: String = "", purpose: String = "") {
        self.id = id
        self.name = name
        self.iban = iban
        self.edrpou = edrpou
        self.purpose = purpose
    }
}

/// The payer's own details; a single row with id "me".
@Table
public struct TaxProfile: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var rnokpp = ""
}

/// The user moved a FOP card tax payment to another quarter; the id is a hash of the transaction id.
@Table
public struct TaxPaymentQuarter: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var transactionID = ""
    public var quarter = ""
}

/// The user put a payment off in Review; the id is a hash of the transaction id, so every device agrees.
@Table
public struct ReviewLater: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var transactionID = ""
    public var markedAt = Date(timeIntervalSince1970: 0)
}

/// Money lent or borrowed between the user and a person. The id is a hash of a random id, so the record name says nothing.
@Table
public struct Debt: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    /// A DebtDirection raw value.
    public var direction = DebtDirection.iOwe.rawValue
    public var name = ""
    public var amountMinor = 0
    public var currency = "UAH"
    /// yyyy-MM-dd, so the date is the same on every device and in every time zone.
    public var dueDay: String?
    public var createdAt = Date(timeIntervalSince1970: 0)
    /// Set when the user marked it paid.
    public var paidAt: Date?
    /// The bank row this debt was created from ("Lent money" / "Borrowed money"); that row then counts as a transfer.
    public var sourceTransactionID: String?
}

public enum DebtDirection: String, Sendable, Codable, CaseIterable {
    case iOwe = "owe"
    case owedToMe = "owed"
}

/// Part of a debt paid back, in the debt's currency. A bank row marked as a repayment has its id derived
/// from the row's id, so it is one record on every device; one typed by hand has a hash of a random id.
@Table
public struct DebtRepayment: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var debtID = ""
    public var amountMinor = 0
    public var paidAt = Date(timeIntervalSince1970: 0)
    /// The bank row marked as this repayment; it then counts as neither spending nor income.
    public var transactionID: String?
}

/// A deposit, bonds or shares, valued by hand; no amount invested is kept, since top-ups and reinvested income can't be told apart.
/// The id is a hash of a random id, so the record name says nothing.
@Table
public struct Investment: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var name = ""
    /// An InvestmentKind raw value.
    public var kind = InvestmentKind.other.rawValue
    public var currency = "UAH"
    public var createdAt = Date(timeIntervalSince1970: 0)
}

public enum InvestmentKind: String, Sendable, Codable, CaseIterable {
    case deposit
    /// ОВДП, Ukrainian government bonds.
    case bonds
    case stocks
    case other
}

/// A value the user typed; the newest one up to a date is the investment's value then.
@Table
public struct InvestmentValue: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var investmentID = ""
    public var amountMinor = 0
    public var recordedAt = Date(timeIntervalSince1970: 0)
}

/// A spending category the user made. The id is a hash of a random id, so the record name says nothing;
/// rows, rules and decisions store its key, "custom." plus the id, which never meets a built-in key.
@Table
public struct CustomCategory: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var name = ""
    public var symbol = ""
    /// A CategoryFamily raw value; picks the ink.
    public var family = "other"
    public var createdAt = Date(timeIntervalSince1970: 0)

    public var key: String { CustomCategories.key(id: id) }
    public var info: CustomCategoryInfo { CustomCategoryInfo(key: key, name: name, symbol: symbol, family: family) }
}

/// The user's word on a monthly payment in Upcoming: added by hand, not a regular payment, or paid or not in one month.
/// The id is a hash of the merchant key, so every device edits one record and the record name says nothing.
@Table
public struct RecurringMark: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var name = ""
    /// Set with `day` for a payment added by hand; nil for one the app found.
    public var amountMinor: Int?
    public var day: Int?
    /// The currency of `amountMinor`; nil means hryvnias.
    public var currency: String?
    public var isIgnored = false
    /// The month ("yyyy-MM") the user marked as paid or not paid; `markedPaid` says which.
    public var markedMonth: String?
    public var markedPaid = false
    public var updatedAt = Date(timeIntervalSince1970: 0)

    public static func id(for key: String) -> String { StableID.hash("recurring\n\(key)") }
}

/// A monthly spending limit for one category, or for all spending; the same every month, nothing carries over.
/// The id is a hash of the category key, so every device edits one record and the record name says nothing.
@Table
public struct Budget: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    /// A spending category key, or `Budget.total`.
    public var categoryKey = ""
    public var amountMinor = 0
    public var currency = "UAH"
    public var updatedAt = Date(timeIntervalSince1970: 0)

    /// The key of the budget for all spending; no category has it.
    public static let total = "total"

    public static func id(for categoryKey: String) -> String { StableID.hash("budget\n\(categoryKey)") }
}

/// Local only: what Apple Intelligence proposed for a review row, so cards open ready and nothing reruns on launch.
/// The id is a hash of the transaction id; no category and no withdrawal means the model had nothing better than Other.
@Table
public struct AISuggestion: Identifiable, Sendable, Equatable {
    public let id: String
    public var transactionID = ""
    public var categoryKey: String?
    public var isWithdrawal = false

    package init(transactionID: String, categoryKey: String?, isWithdrawal: Bool) {
        self.id = StableID.hash("ai\n\(transactionID)")
        self.transactionID = transactionID
        self.categoryKey = categoryKey
        self.isWithdrawal = isWithdrawal
    }
}

/// Local only: a bank row the bank stopped returning after the user decided on it; kept until the user answers.
@Table
public struct VanishedRow: Identifiable, Sendable, Equatable {
    public let id: String
    public var kept = false
}

/// Local only: how far back and forward each account is loaded.
@Table
public struct SyncCursor: Identifiable, Sendable, Equatable {
    public let id: String
    public var oldest: Date?
    public var newest: Date?

    public init(id: String, oldest: Date? = nil, newest: Date? = nil) {
        self.id = id
        self.oldest = oldest
        self.newest = newest
    }
}

/// CloudKit stores record names unencrypted, so bank rows are keyed by a hash of the bank ids.
public enum StableID {
    public static func account(_ monobankID: String) -> String { hash("account\n\(monobankID)") }

    public static func transaction(account monobankAccountID: String, statement statementID: String) -> String {
        hash("\(monobankAccountID)\n\(statementID)")
    }

    package static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// `version` stops at that migration, for tests of a migration on existing data.
package func migrate(_ database: any DatabaseWriter, upTo version: String? = nil) throws {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
        let tables = [
            """
            CREATE TABLE "accounts" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "bank" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'monobank',
                "kind" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'card',
                "title" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'UAH',
                "iban" TEXT,
                "maskedPans" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "balanceMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            ) STRICT
            """,
            """
            CREATE TABLE "bankTransactions" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "accountID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "occurredAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000',
                "description" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "counterparty" TEXT,
                "counterIban" TEXT,
                "mcc" INTEGER,
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'UAH',
                "opAmountMinor" INTEGER,
                "opCurrency" TEXT,
                "isHold" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            ) STRICT
            """,
            """
            CREATE TABLE "categoryDecisions" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "transactionID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "categoryKey" TEXT,
                "kind" TEXT,
                "replaces" TEXT,
                "decidedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """,
            """
            CREATE TABLE "withdrawalMarks" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "transactionID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "holdingID" TEXT,
                "replaces" TEXT,
                "decidedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """,
            """
            CREATE TABLE "categoryRules" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "merchant" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "sign" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'out',
                "categoryKey" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """,
            """
            CREATE TABLE "holdings" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'UAH',
                "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """,
            """
            CREATE TABLE "holdingValues" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "holdingID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "recordedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """,
            """
            CREATE TABLE "manualEntries" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "holdingID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "occurredAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000',
                "description" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "categoryKey" TEXT
            ) STRICT
            """,
            """
            CREATE TABLE "syncCursors" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "oldest" TEXT,
                "newest" TEXT
            ) STRICT
            """,
        ]
        for sql in tables { try db.execute(sql: sql) }
    }
    migrator.registerMigration("v2") { db in
        try db.execute(sql: """
            CREATE TABLE "nbuRates" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "date" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "rate" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0
            ) STRICT
            """)
    }
    migrator.registerMigration("v3") { db in
        // Coins were typed in hundredths; they now keep 8 decimals.
        for table in ["holdingValues", "manualEntries"] {
            try db.execute(sql: """
                UPDATE "\(table)" SET "amountMinor" = "amountMinor" * 1000000
                WHERE "holdingID" IN (SELECT "id" FROM "holdings" WHERE "currency" IN ('BTC', 'ETH'))
                """)
        }
        let indexes = [
            ("bankTransactions", "occurredAt"), ("bankTransactions", "accountID"), ("categoryDecisions", "transactionID"),
            ("withdrawalMarks", "transactionID"), ("manualEntries", "holdingID"), ("holdingValues", "holdingID"),
            ("nbuRates", "currency"),
        ]
        for (table, column) in indexes {
            try db.execute(sql: #"CREATE INDEX "\#(table)_\#(column)" ON "\#(table)" ("\#(column)")"#)
        }
        // Local only: bumped by every change that can alter classified rows, so they are recomputed only then.
        try db.execute(sql: #"CREATE TABLE "changeCounter" ("id" INTEGER PRIMARY KEY NOT NULL, "value" INTEGER NOT NULL) STRICT"#)
        try db.execute(sql: #"INSERT INTO "changeCounter" VALUES (1, 0)"#)
        let watched = ["accounts", "bankTransactions", "categoryDecisions", "withdrawalMarks", "categoryRules", "holdings", "manualEntries", "nbuRates"]
        for table in watched {
            for op in ["INSERT", "UPDATE", "DELETE"] {
                try db.execute(sql: """
                    CREATE TRIGGER "count_\(table)_\(op.lowercased())" AFTER \(op) ON "\(table)"
                    BEGIN UPDATE "changeCounter" SET "value" = "value" + 1; END
                    """)
            }
        }
    }
    migrator.registerMigration("v4") { db in
        try db.execute(sql: """
            CREATE TABLE "vanishedRows" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "kept" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            ) STRICT
            """)
    }
    migrator.registerMigration("v5") { db in
        try db.execute(sql: """
            CREATE TABLE "cryptoPrices" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "usdt" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "fetchedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
    }
    migrator.registerMigration("v6") { db in
        try db.execute(sql: """
            CREATE TABLE "taxSettings" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "epRate" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0.05,
                "vzRate" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0.01,
                "esvMonthlyMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            ) STRICT
            """)
        try db.execute(sql: """
            CREATE TABLE "taxPayments" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "quarter" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "type" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "paidAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
    }
    migrator.registerMigration("v7") { db in
        try db.execute(sql: """
            CREATE TABLE "taxIncomes" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "day" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'UAH',
                "rate" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 1,
                "uahMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            ) STRICT
            """)
        try db.execute(sql: """
            CREATE TABLE "taxRecipients" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "iban" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "edrpou" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "purpose" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT ''
            ) STRICT
            """)
        try db.execute(sql: """
            CREATE TABLE "taxProfiles" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "rnokpp" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT ''
            ) STRICT
            """)
        try db.execute(sql: """
            CREATE TABLE "taxPaymentQuarters" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "transactionID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "quarter" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT ''
            ) STRICT
            """)
    }
    migrator.registerMigration("v8") { db in
        try db.execute(sql: #"ALTER TABLE "withdrawalMarks" ADD COLUMN "amountMinor" INTEGER"#)
    }
    migrator.registerMigration("v9") { db in
        try db.execute(sql: """
            CREATE TABLE "reviewLaters" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "transactionID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "markedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
    }
    migrator.registerMigration("v10") { db in
        try db.execute(sql: """
            CREATE TABLE "aiSuggestions" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "transactionID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "categoryKey" TEXT,
                "isWithdrawal" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            ) STRICT
            """)
    }
    migrator.registerMigration("v11") { db in
        try db.execute(sql: """
            CREATE TABLE "debts" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "direction" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'owe',
                "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'UAH',
                "dueDay" TEXT,
                "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000',
                "paidAt" TEXT
            ) STRICT
            """)
        try db.execute(sql: """
            CREATE TABLE "debtRepayments" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "debtID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "paidAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000',
                "transactionID" TEXT
            ) STRICT
            """)
        for column in ["debtID", "transactionID"] {
            try db.execute(sql: #"CREATE INDEX "debtRepayments_\#(column)" ON "debtRepayments" ("\#(column)")"#)
        }
        // A bank row marked as a repayment leaves spending, so classified rows are recomputed.
        for op in ["INSERT", "UPDATE", "DELETE"] {
            try db.execute(sql: """
                CREATE TRIGGER "count_debtRepayments_\(op.lowercased())" AFTER \(op) ON "debtRepayments"
                BEGIN UPDATE "changeCounter" SET "value" = "value" + 1; END
                """)
        }
    }
    migrator.registerMigration("v12") { db in
        try db.execute(sql: """
            CREATE TABLE "investments" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "kind" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'other',
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'UAH',
                "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
        try db.execute(sql: """
            CREATE TABLE "investmentValues" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "investmentID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "recordedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
        try db.execute(sql: #"CREATE INDEX "investmentValues_investmentID" ON "investmentValues" ("investmentID")"#)
    }
    migrator.registerMigration("v13") { db in
        try db.execute(sql: """
            CREATE TABLE "customCategories" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "symbol" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "family" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'other',
                "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
        // A category arriving or going changes which keys count as spending, so classified rows are recomputed.
        for op in ["INSERT", "UPDATE", "DELETE"] {
            try db.execute(sql: """
                CREATE TRIGGER "count_customCategories_\(op.lowercased())" AFTER \(op) ON "customCategories"
                BEGIN UPDATE "changeCounter" SET "value" = "value" + 1; END
                """)
        }
    }
    migrator.registerMigration("v14") { db in
        try db.execute(sql: """
            CREATE TABLE "budgets" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "categoryKey" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "currency" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'UAH',
                "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
        // Budgets arriving from iCloud reload Month like any other change.
        for op in ["INSERT", "UPDATE", "DELETE"] {
            try db.execute(sql: """
                CREATE TRIGGER "count_budgets_\(op.lowercased())" AFTER \(op) ON "budgets"
                BEGIN UPDATE "changeCounter" SET "value" = "value" + 1; END
                """)
        }
    }
    migrator.registerMigration("v15") { db in
        try db.execute(sql: """
            CREATE TABLE "recurringMarks" (
                "id" TEXT PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                "amountMinor" INTEGER,
                "day" INTEGER,
                "isIgnored" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "markedMonth" TEXT,
                "markedPaid" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '1970-01-01 00:00:00.000'
            ) STRICT
            """)
        // Marks arriving from iCloud reload Month's recap like any other change.
        for op in ["INSERT", "UPDATE", "DELETE"] {
            try db.execute(sql: """
                CREATE TRIGGER "count_recurringMarks_\(op.lowercased())" AFTER \(op) ON "recurringMarks"
                BEGIN UPDATE "changeCounter" SET "value" = "value" + 1; END
                """)
        }
    }
    migrator.registerMigration("v16") { db in
        try db.execute(sql: """
            ALTER TABLE "holdings" ADD COLUMN "kind" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'cash'
            """)
    }
    migrator.registerMigration("v17") { db in
        try db.execute(sql: """
            ALTER TABLE "debts" ADD COLUMN "sourceTransactionID" TEXT
            """)
        // A debt linked to a bank row takes it out of spending, so classified rows are recomputed when debts change.
        for op in ["INSERT", "UPDATE", "DELETE"] {
            try db.execute(sql: """
                CREATE TRIGGER "count_debts_\(op.lowercased())" AFTER \(op) ON "debts"
                BEGIN UPDATE "changeCounter" SET "value" = "value" + 1; END
                """)
        }
    }
    migrator.registerMigration("v18") { db in
        // Additive, so devices on the older schema keep syncing: a default for the kind, nothing for the rest.
        try db.execute(sql: """
            ALTER TABLE "manualEntries" ADD COLUMN "kind" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'expense'
            """)
        try db.execute(sql: #"ALTER TABLE "manualEntries" ADD COLUMN "toHoldingID" TEXT"#)
        try db.execute(sql: #"ALTER TABLE "manualEntries" ADD COLUMN "createdAt" TEXT"#)
    }
    migrator.registerMigration("v19") { db in
        // Additive with a default, so devices on the older schema keep syncing.
        try db.execute(sql: """
            ALTER TABLE "accounts" ADD COLUMN "creditLimitMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            """)
        try db.execute(sql: """
            ALTER TABLE "holdings" ADD COLUMN "creditLimitMinor" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
            """)
    }
    migrator.registerMigration("v20") { db in
        // Additive and nullable, so devices on the older schema keep syncing.
        try db.execute(sql: #"ALTER TABLE "withdrawalMarks" ADD COLUMN "investmentID" TEXT"#)
    }
    migrator.registerMigration("v21") { db in
        // Additive and nullable, so devices on the older schema keep syncing.
        try db.execute(sql: #"ALTER TABLE "recurringMarks" ADD COLUMN "currency" TEXT"#)
    }
    if let version { try migrator.migrate(database, upTo: version) } else { try migrator.migrate(database) }
}
