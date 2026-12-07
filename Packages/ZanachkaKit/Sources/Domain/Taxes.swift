import Foundation

/// ФОП group 3, ported from the web app's `taxes.ts`.
public enum Taxes {
    public enum TaxType: String, Sendable, Codable, CaseIterable, Hashable {
        case ep = "EP", vz = "VZ", esv = "ESV"
    }

    public struct Setting: Sendable, Equatable {
        public var epRate: Double
        public var vzRate: Double
        public var esvMonthlyMinor: Int
        public init(epRate: Double, vzRate: Double, esvMonthlyMinor: Int) {
            self.epRate = epRate
            self.vzRate = vzRate
            self.esvMonthlyMinor = esvMonthlyMinor
        }
        /// Group 3 rates until the user saves the year; ЄСВ must be entered.
        public static let defaults = Setting(epRate: 0.05, vzRate: 0.01, esvMonthlyMinor: 0)
    }

    /// A ФОП income receipt in hryvnias; `date` is a Kyiv day, yyyy-MM-dd.
    public struct Receipt: Sendable, Equatable {
        public var date: String
        public var uahMinor: Int
        public init(date: String, uahMinor: Int) {
            self.date = date
            self.uahMinor = uahMinor
        }
    }

    public struct Payment: Sendable, Equatable {
        public var quarter: String
        public var type: TaxType
        public var amountMinor: Int
        public init(quarter: String, type: TaxType, amountMinor: Int) {
            self.quarter = quarter
            self.type = type
            self.amountMinor = amountMinor
        }
    }

    public struct Line: Sendable, Equatable {
        public var type: TaxType
        public var due: Int
        public var paid: Int
        /// paid − due; negative means underpaid.
        public var diff: Int
    }

    public struct Quarter: Sendable, Equatable, Identifiable {
        public var quarter: String
        public var income: Int
        public var taxes: [Line]
        public var due: Int
        public var paid: Int
        public var id: String { quarter }
    }

    public struct Deadlines: Sendable, Equatable, Identifiable {
        public var quarter: String
        public var esv: String
        public var declaration: String
        public var payment: String
        public var id: String { quarter }
    }

    /// Taxes are paid after the quarter ends, so a payment counts for the quarter before its date.
    public static func quarterBefore(_ date: String) -> String {
        let year = Int(date.prefix(4)) ?? 0
        let q = Int(quarterOf(date).suffix(1)) ?? 1
        return q == 1 ? "\(year - 1)-Q4" : "\(year)-Q\(q - 1)"
    }

    /// Payment purposes are legal text, always Ukrainian; the user edits them to match the tax cabinet.
    public static func defaultPurpose(_ type: TaxType) -> String {
        switch type {
        case .ep: "*;101;{rnokpp};Єдиний податок за {quarter} квартал {year} року"
        case .vz: "*;101;{rnokpp};Військовий збір за {quarter} квартал {year} року"
        case .esv: "*;101;{rnokpp};ЄСВ за {quarter} квартал {year} року"
        }
    }

    /// Fills {rnokpp}, {quarter} and {year} for a quarter key like 2026-Q3.
    public static func purpose(_ template: String, rnokpp: String, quarter: String) -> String {
        template
            .replacing("{rnokpp}", with: rnokpp)
            .replacing("{quarter}", with: String(quarter.suffix(1)))
            .replacing("{year}", with: String(quarter.prefix(4)))
    }

    /// IBANs as typed or as the bank sends them, compared without spaces or case.
    public static func normalizedIBAN(_ iban: String) -> String {
        iban.filter { !$0.isWhitespace }.uppercased()
    }

    public static func quarterOf(_ date: String) -> String {
        let month = Int(date.dropFirst(5).prefix(2)) ?? 1
        return "\(date.prefix(4))-Q\((month + 2) / 3)"
    }

    /// ЄП and ВЗ are shares of the quarter's income, ЄСВ is the monthly amount × 3.
    public static func quarters(year: Int, receipts: [Receipt], setting: Setting, payments: [Payment]) -> [Quarter] {
        (1...4).map { q in
            let quarter = "\(year)-Q\(q)"
            let income = receipts.filter { quarterOf($0.date) == quarter }.reduce(0) { $0 + $1.uahMinor }
            let due: [TaxType: Int] = [
                .ep: Int((Double(income) * setting.epRate).rounded()),
                .vz: Int((Double(income) * setting.vzRate).rounded()),
                .esv: setting.esvMonthlyMinor * 3,
            ]
            let lines = TaxType.allCases.map { type in
                let paid = payments.filter { $0.quarter == quarter && $0.type == type }.reduce(0) { $0 + $1.amountMinor }
                return Line(type: type, due: due[type]!, paid: paid, diff: paid - due[type]!)
            }
            return Quarter(
                quarter: quarter, income: income, taxes: lines,
                due: lines.reduce(0) { $0 + $1.due }, paid: lines.reduce(0) { $0 + $1.paid })
        }
    }

    /// Declaration within 40 days after the quarter, ЄП and ВЗ within 50, ЄСВ by the 20th of the next month.
    /// A deadline on a weekend moves to Monday.
    public static func deadlines(year: Int) -> [Deadlines] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d))! }
        func workday(_ d: Date) -> Date {
            switch calendar.component(.weekday, from: d) {
            case 7: calendar.date(byAdding: .day, value: 2, to: d)!
            case 1: calendar.date(byAdding: .day, value: 1, to: d)!
            default: d
            }
        }
        func iso(_ d: Date) -> String {
            let c = calendar.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
        return (1...4).map { q in
            let end = date(year, q * 3 + 1, 0)
            return Deadlines(
                quarter: "\(year)-Q\(q)",
                esv: iso(workday(date(year, q * 3 + 1, 20))),
                declaration: iso(workday(calendar.date(byAdding: .day, value: 40, to: end)!)),
                payment: iso(workday(calendar.date(byAdding: .day, value: 50, to: end)!)))
        }
    }
}
