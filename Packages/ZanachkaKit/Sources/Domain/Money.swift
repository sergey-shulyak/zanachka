import Foundation

/// Integer minor units plus an ISO currency code or a coin.
public struct Money: Hashable, Sendable, Codable {
    public var minor: Int
    public var currency: String

    public init(minor: Int, currency: String) {
        self.minor = minor
        self.currency = currency
    }

    /// Shown with their code, not a symbol.
    public static let coins: Set<String> = ["BTC", "ETH", "USDT"]

    /// Digits after the point in one unit: ISO 4217 exponents, 8 for coins (18 for ETH would overflow `Int` above 9 ETH).
    public static func fractionDigits(_ currency: String) -> Int {
        switch currency {
        case "BTC", "ETH": 8
        case "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX", "VND", "VUV", "XAF", "XOF", "XPF": 0
        case "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND": 3
        default: 2
        }
    }

    public var decimal: Decimal { Decimal(minor) / pow(Decimal(10), Self.fractionDigits(currency)) }

    public func formatted(locale: Locale = .current) -> String {
        if Self.coins.contains(currency) {
            let digits = Self.fractionDigits(currency)
            return "\(decimal.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))) \(currency)"
        }
        return decimal.formatted(.currency(code: currency).presentation(.narrow).locale(locale))
    }

    /// Currencies and coins a holding can be kept in.
    public static let holdingCurrencies = ["UAH", "USD", "EUR", "USDT", "BTC", "ETH"]

    /// True for text that is there but can't be saved, e.g. divided by zero; empty text is fine where the amount is optional.
    public static func isInvalid(_ text: String, currency: String, locale: Locale) -> Bool {
        !text.isEmpty && parse(text, currency: currency, locale: locale) == nil
    }

    /// "₴", "$", "€"; coins keep their code.
    public static func symbol(_ currency: String, locale: Locale = .current) -> String {
        if coins.contains(currency) { return currency }
        let zero = Decimal(0).formatted(.currency(code: currency).presentation(.narrow).precision(.fractionLength(0)).locale(locale))
        let symbol = zero.filter { !$0.isNumber && !$0.isWhitespace }
        return symbol.isEmpty ? currency : symbol
    }

    /// A currency picker's choice, "₴ Ukrainian hryvnia"; coins by code.
    public static func pickerName(_ currency: String, locale: Locale = .current) -> String {
        guard !coins.contains(currency), let name = locale.localizedString(forCurrencyCode: currency) else { return currency }
        return "\(symbol(currency, locale: locale)) \(name.prefix(1).uppercased(with: locale))\(name.dropFirst())"
    }

    /// "12.5", "12,5" or a sum like "350 + 240 × 2" in the user's locale to minor units of `currency`; nil when not a number or negative.
    public static func parse(_ text: String, currency: String, locale: Locale) -> Int? {
        guard let value = AmountSum.value(text, locale: locale), value >= 0 else { return nil }
        var raw = value * pow(Decimal(10), fractionDigits(currency))
        var rounded = Decimal()
        NSDecimalRound(&rounded, &raw, 0, .plain)
        guard rounded <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

/// Arithmetic typed into an amount field.
public enum AmountSum {
    public enum Operator: String, CaseIterable, Sendable {
        case add = "+", subtract = "−", multiply = "×", divide = "÷"

        init?(_ c: Character) {
            switch c {
            case "+": self = .add
            case "−", "-": self = .subtract
            case "×", "*": self = .multiply
            case "÷", "/": self = .divide
            default: return nil
            }
        }
    }

    public static func isSum(_ text: String) -> Bool { text.contains { Operator($0) != nil } }

    /// `text` with `op` at its end, in place of one already there; unchanged while there is no number yet.
    public static func appending(_ op: Operator, to text: String) -> String {
        var number = text.trimmingCharacters(in: .whitespaces)
        if let last = number.last, Operator(last) != nil { number = number.dropLast().trimmingCharacters(in: .whitespaces) }
        return number.isEmpty ? text : "\(number) \(op.rawValue) "
    }

    /// × and ÷ before + and −; an operator still waiting for its number is left out. nil when a part is not a number or is divided by zero.
    static func value(_ text: String, locale: Locale) -> Decimal? {
        var numbers = [""], operators: [Operator] = []
        for c in text {
            if let op = Operator(c) {
                operators.append(op)
                numbers.append("")
            } else {
                numbers[numbers.count - 1].append(c)
            }
        }
        numbers = numbers.map { $0.trimmingCharacters(in: .whitespaces) }
        if numbers.count > 1, numbers.last == "" {
            numbers.removeLast()
            operators.removeLast()
        }
        let values = numbers.compactMap { try? Decimal($0, format: .number.locale(locale)) }
        guard values.count == numbers.count else { return nil }
        var terms = [values[0]]
        for (op, v) in zip(operators, values.dropFirst()) {
            switch op {
            case .add: terms.append(v)
            case .subtract: terms.append(-v)
            case .multiply: terms[terms.count - 1] *= v
            case .divide:
                guard v != 0 else { return nil }
                terms[terms.count - 1] /= v
            }
        }
        let total = terms.reduce(0, +)
        return total.isNaN ? nil : total
    }
}

/// A plain grouped number without currency, e.g. "14 875".
public func formatMinor(_ minor: Int, locale: Locale) -> String {
    (Decimal(minor) / 100).formatted(.number.precision(.fractionLength(0...2)).locale(locale))
}

/// JavaScript's Math.round: halves go up.
func roundHalfUp(_ x: Double) -> Int {
    Int((x + 0.5).rounded(.down))
}
