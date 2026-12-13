import CryptoKit
import Foundation
import ImportFeature
import Store
import Testing

@Suite struct ImportTests {
    let day = Date(timeIntervalSince1970: 1_793_000_000)

    func filled() throws -> Store {
        let s = try Store.inMemory()
        try s.save(accounts: [Account(id: "a", title: "black", iban: "UA11")])
        try s.save(transactions: [
            BankTransaction(id: "1", accountID: "a", occurredAt: day, description: "Сільпо", amountMinor: -10_000, currency: "UAH"),
            BankTransaction(id: "2", accountID: "a", occurredAt: day.addingTimeInterval(86_400 * 40), description: "Salary", amountMinor: 900_000, currency: "UAH"),
        ])
        try s.setCategory("groceries", for: "1", at: day)
        let cash = try s.addHolding(name: "Cash $", currency: "USD", amountMinor: 50_000, at: day)
        try s.addManualEntry(from: cash.id, description: "Coffee", amountMinor: 300, categoryKey: "cafes", at: day)
        try s.markWithdrawal("2", into: cash.id, at: day)
        try s.addCustomCategory(name: "Кава", symbol: "cup.and.saucer.fill", family: "lifestyle", at: day)
        try s.setBudget(500_000, for: "groceries", at: day)
        return s
    }

    func sameContent(_ a: ExportFile, _ b: ExportFile) -> Bool {
        var b = b
        b.exportedAt = a.exportedAt
        return a == b
    }

    func webHash(_ date: Date, _ amount: Int, _ text: String) -> String {
        let minute = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).prefix(16)
        return Insecure.SHA1.hash(data: Data("\(minute)|\(amount)|\(text)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    @Test func restoresAnExportAndAddsNothingTheSecondTime() throws {
        let file = try filled().exportFile(at: day)
        let fresh = try Store.inMemory()
        #expect(try fresh.importFile(file) == ImportReport(added: 2))
        #expect(try fresh.customCategories().map(\.name) == ["Кава"])
        #expect(try fresh.budgets().map(\.amountMinor) == [500_000])
        #expect(sameContent(file, try fresh.exportFile()))
        #expect(try fresh.importFile(file) == ImportReport(matched: 2))
        #expect(sameContent(file, try fresh.exportFile()))
    }

    @Test func restoresEveryTableExportWrites() throws {
        let s = try filled()
        try s.save(transactions: [
            BankTransaction(id: "3", accountID: "a", occurredAt: day, description: "Олег", amountMinor: -40_000, currency: "UAH"),
            BankTransaction(id: "4", accountID: "a", occurredAt: day, description: "Tax", amountMinor: -170_000, currency: "UAH"),
        ])
        let debt = try s.addDebt(.iOwe, name: "Олег", amountMinor: 100_000, currency: "UAH", dueDay: "2026-12-20", at: day)
        try s.addRepayment(to: debt.id, amountMinor: 10_000, at: day)
        try s.markRepayment("3", debtID: debt.id)
        let deposit = try s.addInvestment(name: "Deposit", kind: .deposit, currency: "UAH", amountMinor: 1_000_000, at: day)
        try s.recordInvestmentValue(of: deposit.id, amountMinor: 1_010_000, at: day.addingTimeInterval(86_400))
        try s.saveTaxSetting(.init(epRate: 0.05, vzRate: 0.01, esvMonthlyMinor: 190_000), year: 2026)
        try s.saveTaxIncome(day: "2026-10-01", amountMinor: 100_000, currency: "USD", rate: 41.5)
        try s.saveTaxRecipient(TaxRecipient(id: "EP", name: "ГУК", iban: "UA00", edrpou: "123", purpose: "{rnokpp}"), rnokpp: "000")
        try s.addTaxPayment(quarter: "2026-Q3", type: .ep, amountMinor: 50_000, paidAt: day)
        try s.moveTaxPayment(transactionID: "4", to: "2026-Q4")
        try s.markLater("1", at: day)
        let file = try s.exportFile(at: day)
        for count in [file.debts?.count, file.debtRepayments?.count, file.investments?.count, file.investmentValues?.count,
                      file.taxSettings?.count, file.taxIncomes?.count, file.taxRecipients?.count, file.taxProfiles?.count,
                      file.taxPayments?.count, file.taxPaymentQuarters?.count, file.reviewLaters?.count] {
            #expect((count ?? 0) > 0)
        }

        let fresh = try Store.inMemory()
        #expect(try fresh.importFile(file) == ImportReport(added: 4))
        #expect(sameContent(file, try fresh.exportFile()))
        #expect(try fresh.importFile(file) == ImportReport(matched: 4))
        #expect(sameContent(file, try fresh.exportFile()))
    }

    @Test func rowsChangedHereSinceTheExportStayAndAreCounted() throws {
        let file = try filled().exportFile(at: day)
        let local = try filled()
        // The hold settled at a different amount after the export.
        try local.save(transactions: [
            BankTransaction(id: "1", accountID: "a", occurredAt: day, description: "Сільпо", amountMinor: -12_000, currency: "UAH")
        ])
        #expect(try local.importFile(file) == ImportReport(matched: 2, changed: 1))
        #expect(try local.transactions().first { $0.id == "1" }?.amountMinor == -12_000)
    }

    @Test func mismatchKeepsNothing() throws {
        var file = try filled().exportFile(at: day)
        file.totals.accounts["a"]?.sumMinor += 1
        let fresh = try Store.inMemory()
        #expect(throws: TransferError.totalsMismatch) { try fresh.importFile(file) }
        #expect(try fresh.transactions().isEmpty)
        #expect(try fresh.accounts().isEmpty)
    }

    @Test func accountsMatchByIBANThenAsk() throws {
        let local = try Store.inMemory()
        try local.save(accounts: [Account(id: "here", iban: "UA11"), Account(id: "unclaimed", iban: "UA33")])
        var file = ExportFile(exportedAt: day)
        file.accounts = [Account(id: "there", iban: "UA11"), Account(id: "new", iban: "UA22")]
        file.transactions = [
            BankTransaction(id: "t1", accountID: "there", occurredAt: day, description: "A", amountMinor: -100, currency: "UAH"),
            BankTransaction(id: "t2", accountID: "new", occurredAt: day, description: "B", amountMinor: -200, currency: "UAH"),
        ]
        file.totals = file.computedTotals()

        #expect(try local.unmatchedAccounts(in: file).map(\.id) == ["new"])
        #expect(throws: TransferError.needsAccountChoice(["new"])) { try local.importFile(file) }
        try local.importFile(file, choices: ["new": String?.none])
        let rows = Dictionary(uniqueKeysWithValues: try local.transactions().map { ($0.id, $0.accountID) })
        #expect(rows == ["t1": "here", "t2": "new"])
    }

    @Test func twoFileAccountsPickedAsOneLocal() throws {
        let local = try Store.inMemory()
        try local.save(accounts: [Account(id: "here", iban: "UA11")])
        var file = ExportFile(exportedAt: day)
        file.accounts = [Account(id: "old1", iban: "UA22"), Account(id: "old2", iban: "UA33")]
        file.transactions = [
            BankTransaction(id: "t1", accountID: "old1", occurredAt: day, description: "A", amountMinor: -100, currency: "UAH"),
            BankTransaction(id: "t2", accountID: "old2", occurredAt: day, description: "B", amountMinor: -200, currency: "UAH"),
        ]
        file.totals = file.computedTotals()
        let report = try local.importFile(file, choices: ["old1": "here", "old2": "here"])
        #expect(report.added == 2)
        #expect(Set(try local.transactions().map(\.accountID)) == ["here"])
    }

    @Test(arguments: [1, 2])
    func identicalWebRowsUseEachLocalRowOnce(localCopies: Int) throws {
        let local = try Store.inMemory()
        try local.save(accounts: [Account(id: "a")])
        try local.save(transactions: (0..<localCopies).map {
            BankTransaction(id: "synced\($0)", accountID: "a", occurredAt: day, description: "Coffee", amountMinor: -6_000, currency: "UAH")
        })
        var file = ExportFile(exportedAt: day)
        file.accounts = [Account(id: "a")]
        file.transactions = ["w1", "w2"].map {
            BankTransaction(id: $0, accountID: "a", occurredAt: day, description: "Coffee", amountMinor: -6_000, currency: "UAH")
        }
        let hash = webHash(day, -6_000, "Coffee")
        file.webHashes = ["w1": hash, "w2": hash]
        file.frozen = ["w1": .init(categoryKey: "cafes", kind: "expense"), "w2": .init(categoryKey: "cafes", kind: "expense")]
        file.totals = file.computedTotals()

        #expect(try local.importFile(file) == ImportReport(added: 2 - localCopies, matched: localCopies))
        #expect(try local.transactions().count == 2)
        #expect(try local.importFile(file) == ImportReport(matched: 2))
        #expect(try local.transactions().count == 2)
    }

    /// A full export in the web app's format.
    @Test func importsTheWebFormat() throws {
        let monoAccount = "3f435937d504636492574b7ffa8cafa8affd9c2ae143539e2cde99049ba675b9"
        let local = try Store.inMemory()
        try local.save(accounts: [Account(id: monoAccount, title: "black", iban: "UA000000000000000000000000001")])
        try local.save(transactions: [
            BankTransaction(
                id: "974f6402745ead03b305c4f1e5fc42733d24aa844cbe5045ca2932394bdb0c0a", accountID: monoAccount,
                occurredAt: try Date("2026-11-20T09:15:30Z", strategy: .iso8601), description: "АТБ", amountMinor: -12_345, currency: "UAH"),
            BankTransaction(
                id: "4060a0bd90ba5f7a9ee4e5a3186d1f426eb1f3c502e6b8c772ec7befe1698747", accountID: monoAccount,
                occurredAt: try Date("2026-11-21T18:02:41Z", strategy: .iso8601), description: "Coffee", amountMinor: -6_000, currency: "UAH"),
        ])

        let file = try ExportFile.decode(Data(Self.webExample.utf8))
        let report = try local.importFile(file)
        #expect(report == ImportReport(added: 1, matched: 2, unconvertedRules: 1))
        #expect(try local.category(for: "974f6402745ead03b305c4f1e5fc42733d24aa844cbe5045ca2932394bdb0c0a")?.categoryKey == "groceries")
        #expect(try local.category(for: "4060a0bd90ba5f7a9ee4e5a3186d1f426eb1f3c502e6b8c772ec7befe1698747")?.categoryKey == "cafes")
        #expect(try local.category(for: "web-txn-3")?.categoryKey == "housing")
        #expect(try local.accounts().first { $0.id == "web-account-7" }?.kind == "manual")
        #expect(try local.importFile(file) == ImportReport(matched: 3, unconvertedRules: 1))
    }

    static let webExample = """
        {
          "version": 1,
          "exportedAt": "2026-11-30T10:00:00.000Z",
          "accounts": [
            {"id": "3f435937d504636492574b7ffa8cafa8affd9c2ae143539e2cde99049ba675b9", "bank": "monobank", "kind": "card",
             "title": "black", "currency": "UAH", "iban": "UA000000000000000000000000001", "maskedPans": "444433******3333", "balanceMinor": 0},
            {"id": "web-account-7", "bank": "kredobank", "kind": "card", "title": "Kredo", "currency": "UAH",
             "iban": "UA000000000000000000000000002", "maskedPans": "", "balanceMinor": 0}
          ],
          "transactions": [
            {"id": "974f6402745ead03b305c4f1e5fc42733d24aa844cbe5045ca2932394bdb0c0a",
             "accountID": "3f435937d504636492574b7ffa8cafa8affd9c2ae143539e2cde99049ba675b9",
             "occurredAt": "2026-11-20T09:15:30.000Z", "description": "АТБ", "mcc": 5411,
             "amountMinor": -12345, "currency": "UAH", "isHold": false},
            {"id": "web-txn-2", "accountID": "3f435937d504636492574b7ffa8cafa8affd9c2ae143539e2cde99049ba675b9",
             "occurredAt": "2026-11-21T18:02:00.000Z", "description": "Coffee",
             "amountMinor": -6000, "currency": "UAH", "isHold": false},
            {"id": "web-txn-3", "accountID": "web-account-7",
             "occurredAt": "2026-11-25T08:00:00.000Z", "description": "Rent",
             "amountMinor": -700000, "currency": "UAH", "isHold": false}
          ],
          "categoryDecisions": [], "withdrawalMarks": [], "categoryRules": [],
          "holdings": [], "holdingValues": [], "manualEntries": [],
          "webHashes": {"web-txn-2": "bf301d91e65d00e6b259391fcf19c19a91b62d5d"},
          "frozen": {
            "974f6402745ead03b305c4f1e5fc42733d24aa844cbe5045ca2932394bdb0c0a": {"categoryKey": "groceries", "kind": "expense"},
            "web-txn-2": {"categoryKey": "cafes", "kind": "expense"},
            "web-txn-3": {"categoryKey": "housing", "kind": "expense"}
          },
          "unconvertedRules": ["^ATB.*"],
          "totals": {
            "accounts": {
              "3f435937d504636492574b7ffa8cafa8affd9c2ae143539e2cde99049ba675b9": {"count": 2, "sumMinor": -18345},
              "web-account-7": {"count": 1, "sumMinor": -700000}
            },
            "months": {
              "3f435937d504636492574b7ffa8cafa8affd9c2ae143539e2cde99049ba675b9 2026-11": {"count": 2, "sumMinor": -18345},
              "web-account-7 2026-11": {"count": 1, "sumMinor": -700000}
            },
            "categories": {
              "groceries UAH": {"count": 1, "sumMinor": -12345},
              "cafes UAH": {"count": 1, "sumMinor": -6000},
              "housing UAH": {"count": 1, "sumMinor": -700000}
            }
          }
        }
        """
}
