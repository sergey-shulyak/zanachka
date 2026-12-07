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

    /// "12.5" or "12,5" in the user's locale to minor units of `currency`; nil when not a number or negative.
    public static func parse(_ text: String, currency: String, locale: Locale) -> Int? {
        guard let value = try? Decimal(text.trimmingCharacters(in: .whitespaces), format: .number.locale(locale)), value >= 0 else {
            return nil
        }
        var raw = value * pow(Decimal(10), fractionDigits(currency))
        var rounded = Decimal()
        NSDecimalRound(&rounded, &raw, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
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
