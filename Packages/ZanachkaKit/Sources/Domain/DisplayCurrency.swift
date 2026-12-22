import Foundation

/// The currency Savings' total and Overview's totals are shown in; everything else stays in its own currency.
public enum DisplayCurrency: String, CaseIterable, Identifiable, Sendable {
    case uah = "UAH", usd = "USD", eur = "EUR", pln = "PLN", gbp = "GBP"

    public static let key = "zanachka.displayCurrency"
    public var id: String { rawValue }

    /// An unknown stored value means hryvnias.
    public init(stored: String) { self = Self(rawValue: stored) ?? .uah }

    /// Hryvnias, or this currency when `rate` (hryvnias per unit) is known; never a zero or a wrong symbol.
    public func money(_ uahMinor: Int, rate: Double?) -> Money {
        guard self != .uah, let rate, rate > 0,
            let minor = FX.convert(uahMinor, from: "UAH", to: rawValue, rate: { _ in rate })
        else { return Money(minor: uahMinor, currency: "UAH") }
        return Money(minor: minor, currency: rawValue)
    }

    /// The NBU date a month's amounts convert at: the latest day up to today for the current month, its last day for a past one.
    public static func rateDay(_ month: MonthKey, now: Date = Date(), calendar: Calendar = .current) -> String {
        let last = month.interval(in: calendar).end.addingTimeInterval(-1)
        if last >= now { return FX.nbuDate(now) }
        let c = calendar.dateComponents([.year, .month, .day], from: last)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
