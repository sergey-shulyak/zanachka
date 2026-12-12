import Domain
import Foundation

extension Store {
    /// Invented data for previews, `-fixtures` and the onboarding demo: no real names or cards.
    public static func sample(now: Date = Date(), calendar: Calendar = .current) throws -> Store {
        let store = try Store.inMemory()
        let card = Account(id: "sample-card", title: "black", maskedPans: "444433******0001", balanceMinor: 2_412_050, creditLimitMinor: 1_000_000)
        let jar = Account(id: "sample-jar", kind: "jar", title: "Vacation", balanceMinor: 1_800_000)
        try store.save(accounts: [card, jar])

        let merchants: [(String, Int?, ClosedRange<Int>)] = [
            ("Green Basket", 5411, 18_000...160_000), ("Corner Bakery", 5462, 4_500...12_000),
            ("Café Lumen", 5814, 9_000...42_000), ("City Metro", 4111, 800...800),
            ("Fuel Point", 5541, 90_000...180_000), ("Pharma Plus", 5912, 12_000...65_000),
            ("Book Nook", 5942, 25_000...70_000), ("Streamly", 4899, 19_900...19_900),
            ("Mira Hair Studio", 7230, 45_000...90_000), ("Unknown shop 24", nil, 5_000...60_000),
        ]
        var rng = SplitMix(seed: 7)
        var txns: [BankTransaction] = []
        let today = calendar.startOfDay(for: now)
        for dayOffset in 0..<90 {
            let day = calendar.date(byAdding: .day, value: -dayOffset, to: today)!
            for i in 0..<Int(rng.next() % 4) + 1 {
                let m = merchants[Int(rng.next() % UInt64(merchants.count))]
                let amount = m.2.lowerBound + Int(rng.next() % UInt64(m.2.count))
                let at = day.addingTimeInterval(TimeInterval(9 * 3600 + i * 2 * 3600 + Int(rng.next() % 3000)))
                guard at <= now else { continue }
                txns.append(BankTransaction(
                    id: "sample-\(dayOffset)-\(i)", accountID: card.id, occurredAt: at, description: m.0, mcc: m.1,
                    amountMinor: -amount, currency: "UAH"))
            }
            if calendar.component(.day, from: day) == 5 {
                txns.append(BankTransaction(
                    id: "sample-salary-\(dayOffset)", accountID: card.id, occurredAt: day.addingTimeInterval(10 * 3600),
                    description: "Salary", amountMinor: 6_500_000, currency: "UAH"))
                txns.append(BankTransaction(
                    id: "sample-jar-\(dayOffset)", accountID: card.id, occurredAt: day.addingTimeInterval(11 * 3600),
                    description: "To jar «Vacation»", amountMinor: -500_000, currency: "UAH"))
            }
            let bills: [Int: (String, Int?, Int)] = [3: ("Home Internet", 4814, 30_000), 20: ("Phone installment", nil, 125_000), 27: ("Gym Club", 7997, 90_000)]
            if let bill = bills[calendar.component(.day, from: day)], day.addingTimeInterval(8 * 3600) <= now {
                txns.append(BankTransaction(
                    id: "sample-bill-\(dayOffset)", accountID: card.id, occurredAt: day.addingTimeInterval(8 * 3600),
                    description: bill.0, mcc: bill.1, amountMinor: -bill.2, currency: "UAH"))
            }
        }
        try store.save(transactions: txns)
        let start = calendar.date(byAdding: .day, value: -60, to: today)!
        let cash = try store.addHolding(name: "Cash $", currency: "USD", amountMinor: 40_000, at: start)
        try store.recordValue(of: cash.id, amountMinor: 35_000, at: calendar.date(byAdding: .day, value: -30, to: today)!)
        try store.save(rates: [NBURate(date: FX.nbuDate(start), currency: "USD", rate: 41.5)])
        try store.addHolding(name: "Cash ₴", currency: "UAH", amountMinor: 520_000, at: start)
        try store.addHolding(name: "Revolut", currency: "EUR", amountMinor: 85_000, kind: "card", creditLimitMinor: 100_000, at: start)
        let due = { (days: Int) in DueDay.string(calendar.date(byAdding: .day, value: days, to: today)!, calendar: calendar) }
        try store.addDebt(.iOwe, name: "Ostap", amountMinor: 300_000, currency: "UAH", dueDay: due(6), at: start)
        let lent = try store.addDebt(.owedToMe, name: "Marta", amountMinor: 20_000, currency: "USD", dueDay: due(-2), at: start)
        try store.addRepayment(to: lent.id, amountMinor: 5_000, at: calendar.date(byAdding: .day, value: -20, to: today)!)
        try store.addDebt(.owedToMe, name: "Book club", amountMinor: 80_000, currency: "UAH", dueDay: nil, at: start)
        return store
    }
}

/// Deterministic, so previews look the same every time.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
