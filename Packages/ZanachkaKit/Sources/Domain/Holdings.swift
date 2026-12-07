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

    public init(occurredAt: Date, amountMinor: Int) {
        self.occurredAt = occurredAt
        self.amountMinor = amountMinor
    }
}

/// The latest snapshot at or before `date`, carried forward, plus the movements after it.
public func holdingBalance(snapshots: [HoldingSnapshot], movements: [HoldingMovement], at date: Date) -> Int {
    let base = snapshots.filter { $0.recordedAt <= date }.max { $0.recordedAt < $1.recordedAt }
    return movements
        .filter { m in m.occurredAt <= date && (base.map { m.occurredAt > $0.recordedAt } ?? true) }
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
