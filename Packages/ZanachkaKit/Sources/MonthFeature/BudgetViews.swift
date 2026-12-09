import DesignSystem
import Domain
import Store
import SwiftUI

/// A month's spending against a budget: spent of budget, a bar, then what is left or over; amber from 80%.
struct BudgetSummary: View {
    let use: BudgetUse
    @Environment(\.locale) private var locale

    var body: some View {
        let warn = use.level != .fine
        VStack(alignment: .leading, spacing: 8) {
            Text("budget.of \(money(use.spentMinor)) \(money(use.budgetMinor))", bundle: #bundle)
                .font(.amount(.title3))
                .monospacedDigit()
                .fontDesign(.rounded)
                .foregroundStyle(warn ? Color.amber : Color.ink)
            ProgressView(value: min(max(use.share, 0), 1))
                .tint(warn ? Color.amber : Color.accent)
                .accessibilityHidden(true)
            Group {
                if use.spentMinor > use.budgetMinor {
                    Text("budget.over \(money(use.spentMinor - use.budgetMinor))", bundle: #bundle)
                } else {
                    Text("budget.left \(money(use.budgetMinor - use.spentMinor))", bundle: #bundle)
                }
            }
            .font(.subheadline)
            .foregroundStyle(warn ? Color.amber : Color.ink.opacity(0.85))
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    func money(_ minor: Int) -> String { Money.uah(minor).formatted(locale: locale) }
}

/// A list section with the budget, or a button to set one; either opens the budget sheet.
struct BudgetSection: View {
    /// nil is the budget for all spending.
    let key: String?
    let use: BudgetUse?
    /// The page owns the sheet: this section can be rebuilt while it is open.
    @Binding var editing: Bool

    var body: some View {
        WalletSection {
            if let use {
                Button { editing = true } label: {
                    BudgetSummary(use: use)
                        // A plain button hits only drawn pixels; the whole row should take the tap.
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("budget.edit.hint", bundle: #bundle))
            } else {
                // Styled like the list's other add rows (Add payment, Add debt).
                Button { editing = true } label: {
                    Label { Text("budget.set", bundle: #bundle) } icon: { Image(systemName: "plus") }
                }
                .tint(Color.accent)
            }
        } header: {
            Text("budget.title", bundle: #bundle)
        }
    }
}

/// Sets, changes or removes one monthly budget, in hryvnias.
struct BudgetSheet: View {
    let key: String?
    let current: Int?
    let model: MonthModel
    @State private var amount = ""
    @State private var failed = false
    @State private var confirmingRemove = false
    @State private var initial = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            Form {
                AmountEntry(Text("budget.amount", bundle: #bundle), text: $amount, currency: "UAH") {
                    if let key { Text(CategoryStyle.name(key)) } else { Text("budget.total.name", bundle: #bundle) }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("budget.note", bundle: #bundle)
                        if failed { Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber) }
                    }
                }
                if current != nil {
                    Section {
                        Button(role: .destructive) { confirmingRemove = true } label: { Text("budget.remove", bundle: #bundle) }
                            .confirmationDialog(Text("budget.remove.confirm", bundle: #bundle), isPresented: $confirmingRemove, titleVisibility: .visible) {
                                Button(role: .destructive) { save(nil) } label: { Text("budget.remove.action", bundle: #bundle) }
                            }
                    }
                }
            }
            .navigationTitle(Text("budget.title", bundle: #bundle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardButton(isDirty: amount != initial) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { if let minor { save(minor) } }
                        .disabled(minor == nil || minor == current)
                }
            }
            .onAppear {
                guard amount.isEmpty, let current else { return }
                amount = Money(minor: current, currency: "UAH").decimal.formatted(.number.grouping(.never).locale(locale))
                initial = amount
            }
        }
        .interactiveDismissDisabled(amount != initial)
    }

    var minor: Int? {
        Money.parse(amount, currency: "UAH", locale: locale).flatMap { $0 > 0 ? $0 : nil }
    }

    func save(_ minor: Int?) {
        Task {
            if await model.setBudget(minor, for: key) { dismiss() } else { failed = true }
        }
    }
}

#Preview("Budget sheet, uk, largest text") {
    BudgetSheet(key: "groceries", current: 800_000, model: MonthModel(store: try! .sample()))
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("Budget summaries") {
    List {
        BudgetSummary(use: BudgetUse(key: "groceries", spentMinor: 420_000, budgetMinor: 800_000))
        BudgetSummary(use: BudgetUse(key: "groceries", spentMinor: 690_000, budgetMinor: 800_000))
        BudgetSummary(use: BudgetUse(key: nil, spentMinor: 3_250_000, budgetMinor: 3_000_000))
    }
}
