import DesignSystem
import Domain
import Store
import SwiftUI

/// Marks a bank row as repaying a debt: it then counts as neither spending nor income.
/// A debt named in the row, or with exactly the row's amount left, is suggested first; the user confirms.
struct RepaymentPicker: View {
    let model: MonthModel
    let row: MonthOverview.Row
    /// Set when pushed inside the receipt: no stack of its own, and choosing closes the receipt.
    var done: (() -> Void)?
    @State private var debts: [DebtsOverview.Item]?
    @State private var failed = false
    /// A debt in a third currency asks how much of it was repaid, pre-filled at the NBU rate.
    @State private var converting: DebtsOverview.Item?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        List {
                if let debts, debts.isEmpty {
                    ContentUnavailableView {
                        Text("repayment.none", bundle: #bundle)
                    } description: {
                        Text("repayment.none.note", bundle: #bundle)
                    }
                } else if let debts {
                    WalletSection {
                        ForEach(debts) { d in
                            Button {
                                if d.currency != row.currency, d.currency != row.opCurrency { return converting = d }
                                Task {
                                    if await model.markRepayment(row.id, debtID: d.id) { finish() } else { failed = true }
                                }
                            } label: {
                                LabeledContent {
                                    if d.id == suggested?.id { Text("withdrawal.suggested", bundle: #bundle) }
                                } label: {
                                    Text(verbatim: d.name)
                                    Text(Money(minor: d.remainingMinor, currency: d.currency).formatted(locale: locale))
                                }
                            }
                        }
                    } footer: {
                        if failed {
                            Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber)
                        } else {
                            Text("repayment.note", bundle: #bundle)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(Text("repayment.title", bundle: #bundle))
            .toolbar {
                if done == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { dismiss() }
                    }
                }
            }
            .navigationDestination(isPresented: Binding(get: { converting != nil }, set: { if !$0 { converting = nil } })) {
                if let converting {
                    RepaymentAmountStep(model: model, row: row, debt: converting) { finish() }
                }
            }
            .task {
                let list = await model.openDebts(for: row)
                debts = list.filter(matches) + list.filter { !matches($0) }
            }
            .sheetStack(done == nil, detents: [.medium, .large])
    }

    func finish() {
        if let done { done() } else { dismiss() }
    }

    func matches(_ d: DebtsOverview.Item) -> Bool {
        let named = !d.name.isEmpty && row.description.localizedStandardContains(d.name)
        let amount = d.currency == row.currency && abs(row.amountMinor) == d.remainingMinor
        return named || amount
    }

    var suggested: DebtsOverview.Item? { debts?.first.flatMap { matches($0) ? $0 : nil } }
}

/// How much of a debt in another currency the row repaid; the user corrects the NBU estimate.
struct RepaymentAmountStep: View {
    let model: MonthModel
    let row: MonthOverview.Row
    let debt: DebtsOverview.Item
    let done: () -> Void
    @State private var amount = ""
    @State private var failed = false
    @Environment(\.locale) private var locale

    var body: some View {
        Form {
            WalletSection {
                TextField(text: $amount) { Text("repayment.amount.field \(debt.currency)", bundle: #bundle) }
                    .font(.amount(.title2))
                    #if os(iOS)
                        .keyboardType(.decimalPad)
                    #endif
            } footer: {
                if failed {
                    Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber)
                } else {
                    Text("repayment.amount.footer", bundle: #bundle)
                }
            }
        }
        .navigationTitle(Text(verbatim: debt.name))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) {
                    guard let minor else { return }
                    Task {
                        if await model.markRepayment(row.id, debtID: debt.id, amountMinor: minor) { done() } else { failed = true }
                    }
                }
                .disabled(minor == nil)
            }
        }
        .task {
            guard amount.isEmpty, let estimate = await model.withdrawalEstimate(row.id, into: debt.currency) else { return }
            amount = Money(minor: estimate, currency: debt.currency).decimal
                .formatted(.number.precision(.fractionLength(0...Money.fractionDigits(debt.currency))).grouping(.never).locale(locale))
        }
    }

    var minor: Int? {
        Money.parse(amount, currency: debt.currency, locale: locale).flatMap { $0 > 0 ? $0 : nil }
    }
}
