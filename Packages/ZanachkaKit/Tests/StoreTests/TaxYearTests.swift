import Domain
import Foundation
import Store
import Testing

@Suite struct TaxYearTests {
    func kyiv(_ text: String) -> Date { try! Date(text + "T12:00:00+02:00", strategy: .iso8601) }

    func store() throws -> Store {
        let s = try Store.inMemory()
        try s.save(accounts: [
            Account(id: "fop", title: "fop", currency: "UAH"),
            Account(id: "black", title: "black", currency: "UAH"),
        ])
        try s.saveTaxRecipient(TaxRecipient(id: "EP", name: "ГУК", iban: "UA11 2233", edrpou: "123", purpose: Taxes.defaultPurpose(.ep)), rnokpp: "1234567890")
        try s.saveTaxRecipient(TaxRecipient(id: "ESV", name: "ГУ ДПС", iban: "UA99", edrpou: "456", purpose: ""), rnokpp: "1234567890")
        return s
    }

    func txn(_ id: String, account: String = "fop", on day: String, amount: Int, iban: String?) -> BankTransaction {
        BankTransaction(id: id, accountID: account, occurredAt: kyiv(day), description: "", counterIban: iban, amountMinor: amount, currency: "UAH")
    }

    @Test func typedIncomeIsConvertedAndCounted() throws {
        let s = try store()
        try s.saveTaxIncome(day: "2026-09-03", amountMinor: 300_000, currency: "USD", rate: 41.2620)
        try s.saveTaxIncome(day: "2026-09-21", amountMinor: 12_400_000, currency: "UAH", rate: 1)
        try s.saveTaxIncome(day: "2025-12-30", amountMinor: 100, currency: "UAH", rate: 1)
        let y = try s.taxYear(2026)
        #expect(y.incomes.map(\.uahMinor) == [12_378_600, 12_400_000])
        #expect(y.quarters[2].income == 24_778_600)
        #expect(y.rnokpp == "1234567890")
    }

    @Test func incomeUsesTheCurrencysDecimalPlaces() throws {
        let s = try store()
        // ¥1 000 has no minor units: ₴270.
        let yen = try s.saveTaxIncome(day: "2026-09-03", amountMinor: 1_000, currency: "JPY", rate: 0.27)
        #expect(yen.uahMinor == 27_000)
    }

    @Test func sharedIBANAlwaysCountsAsTheFirstTax() throws {
        let s = try store()
        try s.saveTaxRecipient(TaxRecipient(id: "VZ", name: "ГУК", iban: "UA112233", edrpou: "123", purpose: ""), rnokpp: "1234567890")
        try s.save(transactions: [txn("ep", on: "2026-11-10", amount: -1_000_000, iban: "UA112233")])
        for _ in 0..<5 {
            #expect(try s.taxYear(2026).payments.map(\.type) == [.ep])
        }
    }

    @Test func fopCardPaymentsToSavedIBANsCountForQuarterBefore() throws {
        let s = try store()
        try s.save(transactions: [
            txn("ep", on: "2026-11-10", amount: -1_000_000, iban: "UA112233"),
            txn("esv", on: "2026-10-15", amount: -570_702, iban: "ua99"),
            txn("other", on: "2026-11-10", amount: -5_000, iban: "UA00"),
            txn("personal", account: "black", on: "2026-11-10", amount: -1_000, iban: "UA112233"),
            txn("q4", on: "2027-02-01", amount: -7_000, iban: "UA112233"),
        ])
        let y = try s.taxYear(2026)
        #expect(Set(y.payments.map(\.id)) == ["ep", "esv", "q4"])
        let q3 = y.quarters[2].taxes
        #expect(q3.first { $0.type == .ep }?.paid == 1_000_000)
        #expect(q3.first { $0.type == .esv }?.paid == 570_702)
        #expect(y.quarters[3].taxes.first { $0.type == .ep }?.paid == 7_000)
    }

    @Test func movedPaymentCountsForChosenQuarter() throws {
        let s = try store()
        try s.save(transactions: [txn("ep", on: "2026-11-10", amount: -1_000, iban: "UA112233")])
        try s.moveTaxPayment(transactionID: "ep", to: "2026-Q4")
        try s.addTaxPayment(quarter: "2026-Q4", type: .vz, amountMinor: 50, paidAt: kyiv("2026-12-01"))
        let y = try s.taxYear(2026)
        #expect(y.quarters[2].paid == 0)
        #expect(y.quarters[3].taxes.first { $0.type == .ep }?.paid == 1_000)
        #expect(y.quarters[3].taxes.first { $0.type == .vz }?.paid == 50)
    }
}
