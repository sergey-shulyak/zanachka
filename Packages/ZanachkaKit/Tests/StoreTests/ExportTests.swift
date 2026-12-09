import Foundation
import Store
import Testing

@Suite struct ExportTests {
    let day = Date(timeIntervalSince1970: 1_793_000_000)

    func filled() throws -> Store {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a", title: "black", iban: "UA11")])
        try s.save(transactions: [
            BankTransaction(id: "1", accountID: "a", occurredAt: day, description: "Сільпо, Київ", amountMinor: -10_000, currency: "UAH"),
            BankTransaction(id: "2", accountID: "a", occurredAt: day.addingTimeInterval(86_400 * 40), description: "Salary", amountMinor: 900_000, currency: "UAH"),
        ])
        try s.setCategory("groceries", for: "1", at: day)
        let cash = try s.addHolding(name: "Cash $", currency: "USD", amountMinor: 50_000, at: day)
        try s.addManualEntry(from: cash.id, description: "Coffee", amountMinor: 300, categoryKey: "cafes", at: day, createdAt: day)
        try s.markWithdrawal("2", into: cash.id, at: day)
        return s
    }

    @Test func jsonRoundTripsWithPassword() throws {
        let file = try filled().exportFile(at: day)
        #expect(file.totals == file.computedTotals())
        #expect(file.totals.accounts["a"] == ExportFile.Bucket(count: 2, sumMinor: 890_000))
        let sealed = try ExportSeal.seal(file.json(), password: "secret")
        #expect(ExportSeal.isSealed(sealed))
        #expect(try ExportFile.decode(ExportSeal.open(sealed, password: "secret")) == file)
    }

    @Test func passwordMustBeLongAndTypedTwice() {
        #expect(!ExportSeal.acceptable("1234567", confirm: "1234567"))
        #expect(!ExportSeal.acceptable("12345678", confirm: "12345679"))
        #expect(ExportSeal.acceptable("12345678", confirm: "12345678"))
    }

    @Test func wrongPasswordFails() throws {
        let sealed = try ExportSeal.seal(Data("{}".utf8), password: "secret")
        #expect(throws: TransferError.wrongPassword) { try ExportSeal.open(sealed, password: "nope") }
    }

    @Test func csvQuotesFields() throws {
        let csv = try filled().exportCSV()
        let lines = csv.split(separator: "\r\n")
        #expect(lines.first == "date,account,description,amount,currency,category,kind")
        #expect(lines.count == 4)
        #expect(csv.contains("\"Сільпо, Київ\""))
    }

    @Test func csvKeepsFormulasAsText() throws {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a", title: "black", iban: "UA11")])
        try s.save(transactions: [
            BankTransaction(id: "1", accountID: "a", occurredAt: day, description: "=HYPERLINK(\"x\")", amountMinor: -1_250, currency: "UAH")
        ])
        let row = try #require(try s.exportCSV().split(separator: "\r\n").last)
        #expect(row.contains("\"'=HYPERLINK(\"\"x\"\")\",-12.5,UAH"))
    }
}
