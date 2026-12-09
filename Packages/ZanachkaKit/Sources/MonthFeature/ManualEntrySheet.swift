import DesignSystem
import Domain
import Store
import SwiftUI

/// An expense, income or transfer typed by hand; it changes the chosen holding's balance. `editing` is an existing entry's row.
extension View {
    /// The add-expense sheet, attached above the tabs so the accessory opens it from any tab.
    public func manualEntrySheet(model: MonthModel) -> some View {
        sheet(isPresented: Bindable(model).entering) { ManualEntrySheet(model: model) }
    }
}

struct ManualEntrySheet: View {
    let model: MonthModel
    var editing: MonthOverview.Row?
    /// Set when pushed inside the receipt: no stack of its own, and saving closes the receipt.
    var done: (() -> Void)?
    @State private var holdings: [Holding]?
    @State private var failed = false
    @State private var kind = Kind.expense
    @State private var holdingID: String?
    @State private var toHoldingID: String?
    @State private var description = ""
    @State private var amount = ""
    @State private var category: String?
    @State private var date = Date()
    @State private var initial: String?
    @State private var addingHolding = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Kind: String, CaseIterable, Identifiable {
        case expense, income, transfer
        var id: String { rawValue }
    }

    /// Coins without a price in hryvnias cannot be counted here.
    static func isUnpriced(_ currency: String) -> Bool { currency == "BTC" || currency == "ETH" }

    /// With no holdings yet the purchase comes out of "Cash ₴", created when it is saved.
    static let newCash = "new-cash"

    var body: some View {
        WalletForm {
            if let holdings {
                Section {
                    Picker(selection: $kind) {
                        ForEach(Kind.allCases) { k in
                            switch k {
                            case .expense: Text("entry.kind.expense", bundle: #bundle).tag(k)
                            case .income: Text("entry.kind.income", bundle: #bundle).tag(k)
                            case .transfer: Text("entry.kind.transfer", bundle: #bundle).tag(k)
                            }
                        }
                    } label: {
                        Text("entry.kind", bundle: #bundle)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                AmountEntry(Text("entry.amount", bundle: #bundle), text: $amount, currency: currency, autofocus: editing == nil)
                if kind != .transfer {
                    Section {
                        TextField(text: $description) { Text("entry.description", bundle: #bundle) }
                    }
                }
                WalletSection {
                    Picker(selection: $holdingID) {
                        ForEach(choices(holdings)) { h in
                            Text(verbatim: h.name).tag(Optional(h.id))
                        }
                    } label: {
                        switch kind {
                        case .expense: Text("entry.from", bundle: #bundle)
                        case .income: Text("entry.into", bundle: #bundle)
                        case .transfer: Text("entry.fromTransfer", bundle: #bundle)
                        }
                    }
                    .pickerStyle(navigationLinkAt: typeSize)
                    if kind == .transfer {
                        Picker(selection: $toHoldingID) {
                            if toHoldingID == nil { Text("entry.category.choose", bundle: #bundle).tag(String?.none) }
                            ForEach(destinations(holdings)) { h in
                                Text(verbatim: h.name).tag(Optional(h.id))
                            }
                        } label: {
                            Text("entry.to", bundle: #bundle)
                        }
                        .pickerStyle(navigationLinkAt: typeSize)
                    }
                    Button { addingHolding = true } label: {
                        Label { Text("entry.newHolding", bundle: #bundle) } icon: { Image(systemName: "plus") }
                    }
                    .tint(Color.accent)
                    if kind != .transfer {
                        Picker(selection: $category) {
                            if category == nil { Text("entry.category.choose", bundle: #bundle).tag(String?.none) }
                            ForEach(categoryKeys, id: \.self) { key in
                                Label(CategoryStyle.name(key), systemImage: CategoryStyle.symbol(key)).tag(Optional(key))
                            }
                        } label: {
                            Text("entry.category", bundle: #bundle)
                        }
                        .pickerStyle(navigationLinkAt: typeSize)
                    }
                    DatePicker(selection: $date, in: ...Date()) { Text("entry.date", bundle: #bundle) }
                } footer: {
                    if failed { Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(editing == nil ? Text("entry.title", bundle: #bundle) : Text("entry.edit.title", bundle: #bundle))
        .inlineTitleAtAccessibilitySizes()
        .navigationBarBackButtonHidden(done != nil)
        .interactiveDismissDisabled(isDirty)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                DiscardButton(isDirty: isDirty) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) { save() }
                    .disabled(!canSave)
            }
        }
        .navigationDestination(isPresented: $addingHolding) {
            NewHoldingStep(model: model) { h in
                holdings = (holdings ?? []) + [h]
                holdingID = h.id
            }
        }
        .task {
            // Runs again when the new-holding step pops; the form keeps what was typed.
            guard holdings == nil else { return }
            let list = await model.holdings()
            if let editing {
                kind = Kind(rawValue: editing.kind.rawValue) ?? .expense
                holdingID = editing.holdingID
                toHoldingID = editing.toHoldingID
                description = editing.description
                amount = Money(minor: abs(editing.amountMinor), currency: editing.currency).decimal.formatted(.number.grouping(.never).locale(locale))
                category = editing.categoryKey
                date = editing.occurredAt
            } else {
                // The last purchase's holding and category; a new user starts in hryvnias with no category picked.
                let last = await model.lastManualEntry()
                let usable = list.filter { !Self.isUnpriced($0.currency) }
                holdingID = usable.first { $0.id == last?.holdingID }?.id ?? usable.first { $0.currency == "UAH" }?.id ?? usable.first?.id ?? Self.newCash
                category = last.flatMap { $0.kind == "expense" ? $0.categoryKey : nil }.flatMap { CategoryStyle.expenseKeys.contains($0) ? $0 : nil }
            }
            holdings = list
            initial = snapshot
        }
        .sheetStack(done == nil)
    }

    struct Choice: Identifiable {
        let id: String
        let name: String
        let currency: String
    }

    func choices(_ list: [Holding]) -> [Choice] {
        let usable = list.filter { !Self.isUnpriced($0.currency) || $0.id == holdingID }
        guard !usable.isEmpty else { return [Choice(id: Self.newCash, name: String(localized: "entry.cash", bundle: .module), currency: "UAH")] }
        return usable.map { Choice(id: $0.id, name: $0.name, currency: $0.currency) }
    }

    /// A transfer moves the same amount, so the destination is in the source's currency.
    func destinations(_ list: [Holding]) -> [Choice] {
        choices(list).filter { $0.id != holdingID && $0.currency == currency && $0.id != Self.newCash }
    }

    var categoryKeys: [String] { kind == .income ? BuiltInCategory.income : CategoryStyle.expenseKeys }

    var currency: String { holdings.map(choices)?.first { $0.id == holdingID }?.currency ?? "UAH" }

    var minor: Int? {
        Money.parse(amount, currency: currency, locale: locale).flatMap { $0 > 0 ? $0 : nil }
    }

    var canSave: Bool {
        guard holdingID != nil, minor != nil else { return false }
        return switch kind {
        case .transfer: holdingID != Self.newCash && toHoldingID != nil && toHoldingID != holdingID
        default: category != nil
        }
    }

    var snapshot: String { [kind.rawValue, holdingID ?? "", toHoldingID ?? "", description, amount, category ?? "", "\(date.timeIntervalSince1970)"].joined(separator: "|") }

    var isDirty: Bool { initial.map { $0 != snapshot } ?? false }

    func save() {
        guard let holdingID, let minor, canSave else { return }
        let text = kind == .transfer ? "" : description.trimmingCharacters(in: .whitespaces)
        let key = kind == .transfer ? nil : category
        let to = kind == .transfer ? toHoldingID : nil
        Task {
            var from = holdingID
            if from == Self.newCash {
                guard let cash = await model.addHolding(name: String(localized: "entry.cash", bundle: .module), currency: "UAH", amountMinor: 0) else {
                    return failed = true
                }
                from = cash.id
            }
            let saved = if let editing {
                await model.updateManualEntry(
                    editing.id, from: from, description: text, amountMinor: minor, categoryKey: key, kind: kind.rawValue, to: to, at: date)
            } else {
                await model.addManualEntry(from: from, description: text, amountMinor: minor, categoryKey: key, kind: kind.rawValue, to: to, at: date)
            }
            guard saved else { return failed = true }
            if let done { done() } else { dismiss() }
        }
    }
}

/// A holding added from the purchase sheet, so a first purchase needs no trip to Savings.
struct NewHoldingStep: View {
    let model: MonthModel
    let added: (Holding) -> Void
    @State private var name = ""
    @State private var kind = "cash"
    @State private var currency = "UAH"
    @State private var amount = ""
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        WalletForm {
            WalletSection {
                TextField(text: $name) { Text("entry.newHolding.name", bundle: #bundle) }
                Picker(selection: $kind) {
                    Text("entry.newHolding.kind.cash", bundle: #bundle).tag("cash")
                    Text("entry.newHolding.kind.card", bundle: #bundle).tag("card")
                } label: {
                    Text("entry.newHolding.kind", bundle: #bundle)
                }
                .pickerStyle(.segmented)
                Picker(selection: $currency) {
                    ForEach(Money.holdingCurrencies.filter { !ManualEntrySheet.isUnpriced($0) }, id: \.self) { Text(verbatim: Money.pickerName($0, locale: locale)) }
                } label: {
                    Text("entry.newHolding.currency", bundle: #bundle)
                }
                .pickerStyle(navigationLinkAt: typeSize)
                AmountRow(Text("entry.newHolding.amount", bundle: #bundle), text: $amount, currency: currency)
            } footer: {
                if failed { Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
        }
        .navigationTitle(Text("entry.newHolding.title", bundle: #bundle))
        .inlineTitleAtAccessibilitySizes()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) {
                    let minor = Money.parse(amount, currency: currency, locale: locale) ?? 0
                    Task {
                        guard let h = await model.addHolding(name: trimmed, currency: currency, amountMinor: minor, kind: kind) else { return failed = true }
                        added(h)
                        dismiss()
                    }
                }
                .disabled(trimmed.isEmpty)
            }
        }
    }

    var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
}

/// Marks a bank row as cash taken out into a holding; the holding in the row's currency is suggested first.
struct WithdrawalPicker: View {
    let model: MonthModel
    let row: MonthOverview.Row
    /// Set when pushed inside the receipt: no stack of its own, and choosing closes the receipt.
    var done: (() -> Void)?
    @State private var holdings: [Holding]?
    @State private var failed = false
    /// A coin holding asks how much arrived: exchange fees and spread make any price only an estimate.
    @State private var coinHolding: Holding?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
                if let holdings, holdings.isEmpty {
                    ContentUnavailableView {
                        Text("entry.noHoldings", bundle: #bundle)
                    } description: {
                        Text("entry.noHoldings.note", bundle: #bundle)
                    }
                } else if let holdings {
                    WalletSection {
                        ForEach(holdings) { h in
                            Button {
                                if Money.coins.contains(h.currency) { return coinHolding = h }
                                Task {
                                    if await model.markWithdrawal(row.id, into: h.id) { finish() } else { failed = true }
                                }
                            } label: {
                                LabeledContent {
                                    if h.id == suggested?.id { Text("withdrawal.suggested", bundle: #bundle) }
                                } label: {
                                    Text(verbatim: "\(h.name) · \(h.currency)")
                                }
                            }
                        }
                    } footer: {
                        if failed {
                            Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber)
                        } else {
                            Text("withdrawal.note", bundle: #bundle)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(Text("withdrawal.title", bundle: #bundle))
            .toolbar {
                if done == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { dismiss() }
                    }
                }
            }
            .navigationDestination(isPresented: Binding(get: { coinHolding != nil }, set: { if !$0 { coinHolding = nil } })) {
                if let coinHolding {
                    CoinAmountStep(model: model, row: row, holding: coinHolding) { finish() }
                }
            }
            .task {
                let list = await model.holdings()
                holdings = list.sorted { rank($0) < rank($1) }
            }
            .sheetStack(done == nil, detents: [.medium, .large])
    }

    func finish() {
        if let done { done() } else { dismiss() }
    }

    /// Cash comes out in the operation's currency, e.g. dollars from a hryvnia card abroad.
    func rank(_ h: Holding) -> Int {
        h.currency == (row.opCurrency ?? row.currency) ? 0 : h.currency == row.currency ? 1 : 2
    }

    var suggested: Holding? { holdings?.first.flatMap { rank($0) < 2 ? $0 : nil } }
}

/// The coins a withdrawal bought, pre-filled from the current price; the user types what actually arrived.
struct CoinAmountStep: View {
    let model: MonthModel
    let row: MonthOverview.Row
    let holding: Holding
    let done: () -> Void
    @State private var amount = ""
    @State private var failed = false
    @Environment(\.locale) private var locale

    var body: some View {
        Form {
            AmountEntry(Text("withdrawal.coin.field \(holding.currency)", bundle: #bundle), text: $amount, currency: holding.currency) {
                if failed {
                    Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber)
                } else {
                    Text("withdrawal.coin.footer", bundle: #bundle)
                }
            }
        }
        .navigationTitle(Text("withdrawal.coin.title \(holding.currency)", bundle: #bundle))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) {
                    guard let minor else { return }
                    Task {
                        if await model.markWithdrawal(row.id, into: holding.id, amountMinor: minor) { done() } else { failed = true }
                    }
                }
                .disabled(minor == nil)
            }
        }
        .task {
            guard amount.isEmpty, let estimate = await model.withdrawalEstimate(row.id, into: holding.currency) else { return }
            amount = Money(minor: estimate, currency: holding.currency).decimal
                .formatted(.number.precision(.fractionLength(0...Money.fractionDigits(holding.currency))).grouping(.never).locale(locale))
        }
    }

    var minor: Int? {
        Money.parse(amount, currency: holding.currency, locale: locale).flatMap { $0 > 0 ? $0 : nil }
    }
}

extension View {
    /// A sheet shown on its own gets a stack; pushed inside the receipt it uses the receipt's.
    @ViewBuilder func sheetStack(_ own: Bool, detents: Set<PresentationDetent>? = nil) -> some View {
        if !own {
            self
        } else if let detents {
            NavigationStack { self }.presentationDetents(detents)
        } else {
            NavigationStack { self }
        }
    }
}
