import Testing

@testable import Domain

struct TaxesTests {
    let setting = Taxes.Setting(epRate: 0.05, vzRate: 0.01, esvMonthlyMinor: 190_234)

    @Test func groupsReceiptsByQuarterAndAppliesRates() {
        let q = Taxes.quarters(
            year: 2026,
            receipts: [
                .init(date: "2026-03-31", uahMinor: 10_000_000),
                .init(date: "2026-09-03", uahMinor: 12_378_581),
                .init(date: "2026-09-21", uahMinor: 12_400_000),
            ],
            setting: setting,
            payments: [
                .init(quarter: "2026-Q3", type: .ep, amountMinor: 1_000_000),
                .init(quarter: "2026-Q3", type: .esv, amountMinor: 570_702),
            ])
        #expect(q[0].income == 10_000_000)
        #expect(q[1].income == 0)
        #expect(q[2].income == 24_778_581)
        let lines = q[2].taxes
        #expect(lines[0] == Taxes.Line(type: .ep, due: 1_238_929, paid: 1_000_000, diff: -238_929))
        #expect(lines[1].due == 247_786)
        #expect(lines[2] == Taxes.Line(type: .esv, due: 570_702, paid: 570_702, diff: 0))
        #expect(q[2].due == 1_238_929 + 247_786 + 570_702)
    }

    @Test func namesQuarters() {
        #expect(Taxes.quarterOf("2026-01-01") == "2026-Q1")
        #expect(Taxes.quarterOf("2026-12-31") == "2026-Q4")
    }

    @Test func paymentCountsForQuarterBefore() {
        #expect(Taxes.quarterBefore("2026-11-10") == "2026-Q3")
        #expect(Taxes.quarterBefore("2027-02-09") == "2026-Q4")
    }

    @Test func fillsPurposeTemplate() {
        let text = Taxes.purpose(Taxes.defaultPurpose(.ep), rnokpp: "1234567890", quarter: "2026-Q3")
        #expect(text == "*;101;1234567890;Єдиний податок за 3 квартал 2026 року")
        #expect(Taxes.normalizedIBAN(" ua21 3223 1300 ") == "UA2132231300")
    }

    @Test func followsGroup3Calendar() {
        let d = Taxes.deadlines(year: 2026)
        // Q3 ends Wed 30 Sep: +40 = Mon 9 Nov, +50 = Thu 19 Nov.
        #expect(d[2] == Taxes.Deadlines(quarter: "2026-Q3", esv: "2026-10-20", declaration: "2026-11-09", payment: "2026-11-19"))
        // Q4 ends Thu 31 Dec: +40 = Tue 9 Feb, +50 = Fri 19 Feb.
        #expect(d[3].declaration == "2027-02-09")
        #expect(d[3].payment == "2027-02-19")
        #expect(d[3].esv == "2027-01-20")
    }

    @Test func movesWeekendDeadlineToMonday() {
        // Q1 2026 ends Tue 31 Mar; +40 = Sun 10 May → Mon 11 May.
        #expect(Taxes.deadlines(year: 2026)[0].declaration == "2026-05-11")
    }
}
