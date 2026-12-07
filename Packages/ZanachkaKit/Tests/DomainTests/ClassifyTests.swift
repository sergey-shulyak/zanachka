import Foundation
import Testing

@testable import Domain

private let day: TimeInterval = 86_400
private let t0 = try! Date("2026-09-18T12:00:00Z", strategy: .iso8601)

private func txn(
    _ id: String, account: String = "1", at: Date = t0, description: String = "", mcc: Int? = 4829,
    amount: Int = -100_000, currency: String = "UAH", opAmount: Int? = nil, opCurrency: String? = nil,
    categoryKey: String? = nil, source: CategorySource = .none, needsReview: Bool = true
) -> ClassTxn {
    ClassTxn(
        id: id, accountID: account, occurredAt: at, description: description, mcc: mcc, amountMinor: amount,
        currency: currency, opAmountMinor: opAmount, opCurrency: opCurrency, categoryKey: categoryKey,
        categorySource: source, needsReview: needsReview)
}

private let ctx = ClassifyContext(
    accounts: [
        AccountInfo(id: "1", bank: "monobank", currency: "UAH"),
        AccountInfo(id: "2", bank: "monobank", currency: "UAH", iban: "UA11"),
        AccountInfo(id: "3", bank: "Kredobank", currency: "UAH", maskedPans: ["444422******2222"]),
        AccountInfo(id: "4", bank: "monobank", currency: "USD"),
    ],
    rules: [
        RuleSpec(id: "r1", priority: 10, matchDescRegex: "^MONODirect", matchSign: .outgoing, matchBank: "Kredobank", setsKind: .transfer),
        RuleSpec(id: "r2", priority: 20, matchMcc: [5411], setsCategoryKey: "groceries"),
        RuleSpec(id: "r3", priority: 30, matchDescRegex: "^Кредобанк", matchSign: .incoming, setsKind: .income, setsCategoryKey: "salary"),
    ],
    categoryType: ["groceries": .expense, "salary": .income])

@Suite struct ClassifyTests {
    @Test func linksBothLegsOfADescribedOwnTransfer() {
        let out = txn("a", account: "2", description: "Переказ на картку", amount: -5_000_000)
        let inn = txn("b", account: "1", at: t0 + 2, description: "З гривневого рахунку ФОП", amount: 5_000_000)
        let r = classify(fresh: [out, inn], pool: [], context: ctx).fresh
        #expect(r[0].transferGroup != nil)
        #expect(r[1].transferGroup == r[0].transferGroup)
        #expect(r.map(\.kind) == [.transfer, .transfer])
        #expect(!r[0].needsReview && !r[1].needsReview)
    }

    @Test func sendsALoneDescribedTransferToReview() {
        let r = classify(fresh: [txn("a", description: "Переказ на картку", amount: -500_000)], pool: [], context: ctx).fresh[0]
        #expect(r.kind == .transfer && r.needsReview && r.transferGroup == nil)
    }

    @Test func resolvesAOneLegRuleAndLinksTheLegArrivingNextMonth() {
        let kredo = classify(
            fresh: [txn("k", account: "3", description: "MONODirect", amount: -5_000_000)], pool: [], context: ctx
        ).fresh[0]
        #expect(kredo.kind == .transfer && !kredo.needsReview && kredo.ruleID == "r1" && kredo.transferGroup == nil)

        let mono = txn("m", account: "1", at: t0 + 14 * day, description: "Від: 444422******2222", amount: 5_000_000)
        let r = classify(fresh: [mono], pool: [kredo], context: ctx)
        #expect(r.changed.count == 2)
        #expect(r.fresh[0].transferGroup == r.pool[0].transferGroup)
        #expect(r.fresh[0].kind == .transfer)
    }

    @Test func doesNotPairAPlainExpenseWithAnUnrelatedPayment() {
        let r = classify(
            fresh: [txn("a", account: "1", description: "Person A", amount: -50_000), txn("b", account: "2", description: "Person B", amount: 50_000)],
            pool: [], context: ctx
        ).fresh
        #expect(r[0].transferGroup == nil && r[1].transferGroup == nil)
        #expect(r[0].kind == .expense && r[0].needsReview)
    }

    @Test func marksOwnCurrencyConversionsAsExchange() {
        let usd = txn("u", account: "4", description: "На гривневий рахунок ФОП", amount: -100_000, currency: "USD")
        let uah = txn("h", account: "2", at: t0 + 60, description: "Купівля", amount: 4_452_000, opAmount: 100_000, opCurrency: "USD")
        let r = classify(fresh: [usd, uah], pool: [], context: ctx).fresh
        #expect(r.map(\.kind) == [.exchange, .exchange])
    }

    @Test func appliesRulesWithCategoryKindAndMccSource() {
        let shop = txn("s", mcc: 5411, amount: -48_720)
        let salary = txn("p", account: "3", description: "Кредобанк", mcc: nil, amount: 16_352_344)
        let r = classify(fresh: [shop, salary], pool: [], context: ctx)
        #expect(r.fresh[0].categoryKey == "groceries" && r.fresh[0].categorySource == .mcc)
        #expect(r.fresh[0].kind == .expense && !r.fresh[0].needsReview)
        #expect(r.fresh[1].categoryKey == "salary" && r.fresh[1].categorySource == .rule && r.fresh[1].kind == .income)
        #expect(r.ruleHits["r2"] == 1)
    }

    @Test func neverOverwritesAManualLabel() {
        let manual = txn("x", mcc: 5411, categoryKey: "pets", source: .manual, needsReview: false)
        let r = classify(fresh: [manual], pool: [], context: ctx)
        #expect(r.changed.isEmpty)
        #expect(r.fresh[0].categoryKey == "pets")
    }

    @Test func booksATopUpOfAnOwnJarAsAFinishedTransfer() {
        var jarCtx = ctx
        jarCtx.accounts.append(AccountInfo(id: "9", bank: "monobank", currency: "UAH", jarTitle: "Подушка"))
        let top = txn("50", description: "На банку «Подушка»", amount: -500_000)
        let other = txn("51", account: "2", description: "Поповнення", amount: 500_000)
        let jar = classify(fresh: [top, other], pool: [], context: jarCtx).changed.first { $0.id == "50" }
        #expect(jar?.kind == .transfer && jar?.needsReview == false && jar?.transferGroup == nil)
    }
}
