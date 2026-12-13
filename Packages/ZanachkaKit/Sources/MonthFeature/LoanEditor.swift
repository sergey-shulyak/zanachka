import DesignSystem
import Domain
import Store
import SwiftUI

/// "Lent money" or "Borrowed money": a debt pre-filled from the payment, saved linked to it.
/// The person's name and a due date are the user's to fix; the payment then counts as a transfer.
struct LoanEditor: View {
    let model: MonthModel
    let row: MonthOverview.Row
    /// Set when pushed inside the receipt: no stack of its own, and saving closes the receipt.
    var done: (() -> Void)?
    @State private var name = ""
    @State private var amount = ""
    @State private var currency = "UAH"
    @State private var hasDue = false
    @State private var due = Date()
    @State private var failed = false
    @State private var started = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    private static let currencies = ["UAH", "USD", "EUR", "PLN", "GBP"]

    var body: some View {
        WalletForm {
            WalletSection {
                TextField(text: $name) { Text("loan.name", bundle: #bundle) }
                AmountRow(Text("loan.amount", bundle: #bundle), text: $amount, currency: currency)
                Picker(selection: $currency) {
                    ForEach(currencies, id: \.self) { Text(verbatim: Money.pickerName($0, locale: locale)) }
                } label: {
                    Text("loan.currency", bundle: #bundle)
                }
                .pickerStyle(navigationLinkAt: typeSize)
            } footer: {
                Text(row.amountMinor < 0 ? "loan.lent.note" : "loan.borrowed.note", bundle: #bundle)
            }
            Section {
                Toggle(isOn: $hasDue) { Text("loan.hasDue", bundle: #bundle) }
                if hasDue {
                    DatePicker(selection: $due, displayedComponents: .date) { Text("loan.dueDate", bundle: #bundle) }
                }
            }
            if failed {
                Text("loan.saveFailed", bundle: #bundle).foregroundStyle(Color.amber)
            }
        }
        .navigationTitle(Text(row.amountMinor < 0 ? "month.lent" : "month.borrowed", bundle: #bundle))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if done == nil {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) { save() }
                    .disabled(minor == nil || trimmed.isEmpty)
            }
        }
        .task {
            guard !started else { return }
            started = true
            name = row.description
            currency = row.currency
            amount = Money(minor: abs(row.amountMinor), currency: row.currency).decimal
                .formatted(.number.precision(.fractionLength(0...Money.fractionDigits(row.currency))).grouping(.never).locale(locale))
        }
        .sheetStack(done == nil, detents: [.medium, .large])
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    var currencies: [String] { Self.currencies.contains(currency) ? Self.currencies : Self.currencies + [currency] }

    var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var minor: Int? { Money.parse(amount, currency: currency, locale: locale).flatMap { $0 > 0 ? $0 : nil } }

    func save() {
        guard let minor else { return }
        let dueDay = hasDue ? DueDay.string(due, calendar: calendar) : nil
        let (name, currency) = (trimmed, currency)
        Task {
            if await model.addLoan(from: row, name: name, amountMinor: minor, currency: currency, dueDay: dueDay) {
                if let done { done() } else { dismiss() }
            } else {
                failed = true
            }
        }
    }
}
