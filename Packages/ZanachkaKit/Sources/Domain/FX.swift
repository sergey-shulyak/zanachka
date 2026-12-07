import Foundation

public enum FX {
    /// NBU publishes rates per Kyiv calendar date, whatever the user's time zone.
    public static let kyiv: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return c
    }()

    /// The Kyiv date of an instant, YYYY-MM-DD: the key NBU rates are stored under.
    public static func nbuDate(_ date: Date) -> String {
        let c = kyiv.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Every Kyiv date from `from` through `to`, both YYYY-MM-DD.
    public static func dates(from: String, to: String) -> [String] {
        guard var day = noon(from), let end = noon(to) else { return [] }
        var out: [String] = []
        while day <= end {
            out.append(nbuDate(day))
            day = kyiv.date(byAdding: .day, value: 1, to: day)!
        }
        return out
    }

    private static func noon(_ date: String) -> Date? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return kyiv.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    public static func nbuURL(currency: String, date: String) -> URL {
        URL(string: "https://bank.gov.ua/NBUStatService/v1/statdirectory/exchange?valcode=\(currency)&date=\(date.replacing("-", with: ""))&json")!
    }

    public static func rateKey(date: String, currency: String) -> String { "\(date)|\(currency)" }

    /// NBU has no rate for stablecoins; USDT is valued as USD.
    public static func nbuCurrency(_ currency: String) -> String { currency == "USDT" ? "USD" : currency }

    /// `minor` of `from` in minor units of `to`, through hryvnia rates per unit; nil without a rate.
    public static func convert(_ minor: Int, from: String, to: String, rate: (String) -> Double?) -> Int? {
        if from == to { return minor }
        guard let a = from == "UAH" ? 1 : rate(from), let b = to == "UAH" ? 1 : rate(to), b > 0 else { return nil }
        let units = Double(minor) / pow(10, Double(Money.fractionDigits(from))) * a / b
        return Int((units * pow(10, Double(Money.fractionDigits(to)))).rounded())
    }
}
