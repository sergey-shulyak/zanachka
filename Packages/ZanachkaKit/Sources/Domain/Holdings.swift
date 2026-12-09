import Foundation

/// A typed value of a holding at a point in time; later values replace earlier ones.
public struct HoldingSnapshot: Sendable {
    public var recordedAt: Date
    public var amountMinor: Int

    public init(recordedAt: Date, amountMinor: Int) {
        self.recordedAt = recordedAt
        self.amountMinor = amountMinor
    }
}

/// A change after a snapshot: a withdrawal into the holding (+) or a manual purchase from it (−).
public struct HoldingMovement: Sendable {
    public var occurredAt: Date
    public var amountMinor: Int
    /// When it was typed, if known; a backdated entry typed after a value still counts.
    public var recordedAt: Date?

    public init(occurredAt: Date, amountMinor: Int, recordedAt: Date? = nil) {
        self.occurredAt = occurredAt
        self.amountMinor = amountMinor
        self.recordedAt = recordedAt
    }
}

/// The latest snapshot at or before `date`, carried forward, plus the movements that happened or were typed after it.
public func holdingBalance(snapshots: [HoldingSnapshot], movements: [HoldingMovement], at date: Date) -> Int {
    let base = snapshots.filter { $0.recordedAt <= date }.max { $0.recordedAt < $1.recordedAt }
    return movements
        .filter { m in
            guard m.occurredAt <= date, let base else { return m.occurredAt <= date }
            return m.occurredAt > base.recordedAt || (m.recordedAt.map { $0 > base.recordedAt } ?? false)
        }
        .reduce(base?.amountMinor ?? 0) { $0 + $1.amountMinor }
}

/// The amount of a bank row in the holding's currency, if either leg is in it.
public func withdrawalAmount(
    amountMinor: Int, currency: String, opAmountMinor: Int?, opCurrency: String?, into holdingCurrency: String
) -> Int? {
    if opCurrency == holdingCurrency, let op = opAmountMinor { return abs(op) }
    if currency == holdingCurrency { return abs(amountMinor) }
    return nil
}
