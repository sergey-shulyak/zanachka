import Foundation

/// A calendar month in the user's calendar and time zone.
public struct MonthKey: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public var year: Int
    public var month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(_ date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month], from: date)
        self.init(year: c.year!, month: c.month!)
    }

    public func shifted(_ delta: Int) -> MonthKey {
        let i = year * 12 + (month - 1) + delta
        return MonthKey(year: Int((Double(i) / 12).rounded(.down)), month: ((i % 12) + 12) % 12 + 1)
    }

    /// [start, end) of the month.
    public func interval(in calendar: Calendar) -> DateInterval {
        let start = calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        let end = calendar.date(byAdding: .month, value: 1, to: start)!
        return DateInterval(start: start, end: end)
    }

    public var description: String { String(format: "%04d-%02d", year, month) }

    public static func < (a: MonthKey, b: MonthKey) -> Bool { (a.year, a.month) < (b.year, b.month) }
}
