import Domain
import Foundation
@testable import MonthFeature
import Store
import Testing

@MainActor @Suite struct InvestmentFromPaymentTests {
    @Test func newInvestmentFromAPaymentEndsWithTypedValuePlusPayment() async throws {
        let store = try Store.inMemory()
        let paid = Date(timeIntervalSinceNow: -86_400)
        try store.save(accounts: [Account(id: "a", title: "Card", balanceMinor: 0)])
        try store.save(transactions: [BankTransaction(id: "p", accountID: "a", occurredAt: paid, description: "Broker", mcc: 6211, amountMinor: -50_000, currency: "UAH")])
        let m = MonthModel(store: store, sync: { _ in })

        #expect(await m.addInvestment(from: "p", name: "Bonds", kind: .bonds, currency: "UAH", amountMinor: 100_000))
        let i = try #require(try store.investments().first)
        #expect(i.kind == InvestmentKind.bonds.rawValue)
        #expect(try store.investmentDetail(i.id)?.valueMinor == 150_000)
        #expect(try store.withdrawalMark(for: "p")?.investmentID == i.id)
        #expect(await m.investmentValues()[i.id] == 150_000)
    }

    @Test func emptyValueStartsFromTheOnePayment() async throws {
        let store = try Store.inMemory()
        try store.save(accounts: [Account(id: "a", title: "Card", balanceMinor: 0)])
        try store.save(transactions: [BankTransaction(id: "p", accountID: "a", occurredAt: Date(timeIntervalSinceNow: -3_600), description: "Broker", mcc: 6211, amountMinor: -50_000, currency: "UAH")])
        let m = MonthModel(store: store, sync: { _ in })

        #expect(await m.addInvestment(from: "p", name: "ETF", kind: .stocks, currency: "UAH", amountMinor: 0))
        let i = try #require(try store.investments().first)
        #expect(try store.investmentDetail(i.id)?.valueMinor == 50_000)
    }

    @Test func aPaymentPutIntoAnInvestmentLeavesReview() async throws {
        let store = try Store.inMemory()
        try store.save(accounts: [Account(id: "a", title: "Card", balanceMinor: 0)])
        try store.save(transactions: [BankTransaction(id: "p", accountID: "a", occurredAt: Date(timeIntervalSinceNow: -60), description: "Broker", amountMinor: -50_000, currency: "UAH")])
        let m = MonthModel(store: store, sync: { _ in })
        let month = MonthKey(Date(timeIntervalSinceNow: -60), calendar: .current)
        #expect(try store.monthOverview(month).review.map(\.id) == ["p"])

        #expect(await m.addInvestment(from: "p", name: "ETF", kind: .stocks, currency: "UAH", amountMinor: 0))
        #expect(try store.monthOverview(month).review.isEmpty)
    }
}
