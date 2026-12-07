/// How far a month's spending is into its budget: amber from 80%, and again once all of it is used.
public enum BudgetLevel: Int, Sendable, Comparable {
    case fine, near, reached

    public init(spentMinor: Int, budgetMinor: Int) {
        if budgetMinor <= 0 {
            self = .fine
        } else if spentMinor >= budgetMinor {
            self = .reached
        } else if spentMinor * 5 >= budgetMinor * 4 {
            self = .near
        } else {
            self = .fine
        }
    }

    public static func < (a: BudgetLevel, b: BudgetLevel) -> Bool { a.rawValue < b.rawValue }
}

/// A month's spending against a monthly budget, in hryvnia minor units; `key` nil is the budget for all spending.
public struct BudgetUse: Sendable, Equatable {
    public var key: String?
    public var spentMinor: Int
    public var budgetMinor: Int

    public init(key: String?, spentMinor: Int, budgetMinor: Int) {
        self.key = key
        self.spentMinor = spentMinor
        self.budgetMinor = budgetMinor
    }

    public var level: BudgetLevel { BudgetLevel(spentMinor: spentMinor, budgetMinor: budgetMinor) }
    /// 0.85 for 85%; over 1 once the budget is overspent.
    public var share: Double { budgetMinor > 0 ? Double(spentMinor) / Double(budgetMinor) : 0 }
    /// Whole percent used, rounded down, so 79.9% never reads as the amber 80%.
    public var percent: Int { budgetMinor > 0 ? spentMinor * 100 / budgetMinor : 0 }
}
