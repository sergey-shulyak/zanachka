import DesignSystem
import Domain
import Store
import SwiftUI

/// The year's typed income, one collapsible section per quarter, newest first.
struct IncomeListView: View {
    let model: TaxesModel
    @State private var expanded: Set<String>?
    @State private var editing: Editing?
    @State private var deleting: String?
    @Environment(\.locale) private var locale

    enum Editing: Identifiable {
        case new
        case edit(TaxIncome)
        var id: String {
            switch self {
            case .new: "new"
            case .edit(let i): i.id
            }
        }
    }

    var body: some View {
        let incomes = model.data?.incomes ?? []
        let byQuarter = Dictionary(grouping: incomes) { Taxes.quarterOf($0.day) }
        let quarters = byQuarter.keys.sorted(by: >)
        WalletList {
            if incomes.isEmpty {
                ContentUnavailableView {
                    Text("taxes.income.empty", bundle: #bundle)
                } description: {
                    Text("taxes.income.empty.note", bundle: #bundle)
                } actions: {
                    Button { editing = .new } label: { Text("taxes.addIncome", bundle: #bundle) }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color.onAccent)
                        .tint(Color.accent)
                }
                .listRowBackground(Color.clear)
            }
            ForEach(quarters, id: \.self) { q in
                let rows = byQuarter[q] ?? []
                let open = (expanded ?? [quarters.first ?? ""]).contains(q)
                WalletSection {
                    if open {
                        ForEach(rows.reversed()) { income in
                            Button { editing = .edit(income) } label: { IncomeRow(income: income) }
                                .swipeActions {
                                    // No destructive role here: the row stays while the confirmation asks.
                                    Button { deleting = income.id } label: {
                                        Label { Text("taxes.income.delete", bundle: #bundle) } icon: { Image(systemName: "trash") }
                                    }
                                    .tint(.red)
                                }
                        }
                    }
                } header: {
                    Button {
                        var set = expanded ?? [quarters.first ?? ""]
                        if open { set.remove(q) } else { set.insert(q) }
                        withAnimation(Motion.quick) { expanded = set }
                    } label: {
                        HStack {
                            Text("taxes.quarter \(FOPTaxes.quarterNumber(q))", bundle: #bundle)
                            Spacer()
                            Text(Money.uah(rows.reduce(0) { $0 + $1.uahMinor }).formatted(locale: locale)).monospacedDigit()
                            Image(systemName: "chevron.right")
                                .rotationEffect(.degrees(open ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityValue(Text(open ? "taxes.expanded" : "taxes.collapsed", bundle: #bundle))
                }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text("taxes.incomeTitle \(String(model.year))", bundle: #bundle))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = .new } label: {
                    Label { Text("taxes.addIncome", bundle: #bundle) } icon: { Image(systemName: "plus") }
                }
            }
        }
        .confirmationDialog(
            Text("taxes.income.delete.confirm", bundle: #bundle),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting
        ) { id in
            Button(role: .destructive) { Task { await model.change { try $0.deleteTaxIncome(id) } } } label: {
                Text("taxes.income.delete", bundle: #bundle)
            }
        }
        .sheet(item: $editing) { e in
            switch e {
            case .new: IncomeSheet(model: model, income: nil)
            case .edit(let i): IncomeSheet(model: model, income: i)
            }
        }
    }
}

struct IncomeRow: View {
    let income: TaxIncome
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(FOPTaxes.kyivDate(income.day)?.formatted(.dateTime.day().month(.abbreviated).locale(locale)) ?? income.day)
                .foregroundStyle(Color.textSecondary)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Money(minor: income.amountMinor, currency: income.currency).formatted(locale: locale))
                    .foregroundStyle(Color.ink)
                if income.currency != "UAH" {
                    Text(Money.uah(income.uahMinor).formatted(locale: locale))
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .monospacedDigit()
            .fontDesign(.rounded)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Amount first, the last currency used, today's date; the NBU rate of that day is looked up as it changes.
struct IncomeSheet: View {
    let model: TaxesModel
    let income: TaxIncome?
    @State private var amount: String
    @State private var currency: String
    @State private var date: Date
    @State private var rate = RateState.loading
    @State private var failed = false
    @State private var added = 0
    @FocusState private var amountFocused: Bool
    @AppStorage("zanachka.taxIncomeCurrency") private var lastCurrency = "USD"
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    static let currencies = ["USD", "EUR", "UAH", "GBP", "PLN", "CHF"]

    enum RateState: Equatable { case loading, rate(Double), unpublished, failed }

    init(model: TaxesModel, income: TaxIncome?) {
        self.model = model
        self.income = income
        _amount = State(initialValue: income.map { (Decimal($0.amountMinor) / 100).formatted(.number.grouping(.never)) } ?? "")
        _currency = State(initialValue: income?.currency ?? UserDefaults.standard.string(forKey: "zanachka.taxIncomeCurrency") ?? "USD")
        _date = State(initialValue: income.flatMap { FOPTaxes.kyivDate($0.day) } ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                WalletSection {
                    HStack {
                        TextField(text: $amount) { Text("taxes.income.amount", bundle: #bundle) }
                            .font(.amount(.title2))
                            .monospacedDigit()
                            .fontDesign(.rounded)
                            .focused($amountFocused)
                            #if os(iOS)
                                .keyboardType(.decimalPad)
                            #endif
                        Picker(selection: $currency) {
                            ForEach(Self.currencies + (Self.currencies.contains(currency) ? [] : [currency]), id: \.self) {
                                Text(verbatim: $0).tag($0)
                            }
                        } label: {
                            Text("taxes.income.currency", bundle: #bundle)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    DatePicker(selection: $date, in: ...Date(), displayedComponents: .date) {
                        Text("taxes.income.date", bundle: #bundle)
                    }
                } footer: {
                    conversion
                }
                if income == nil {
                    WalletSection {
                        Button { save(another: true) } label: { Text("taxes.income.saveAndAdd", bundle: #bundle) }
                            .disabled(toSave == nil)
                    } footer: {
                        if added > 0 { Text("taxes.income.added \(added)", bundle: #bundle) }
                    }
                }
                if failed { Text("taxes.saveFailed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
            .navigationTitle(Text(income == nil ? "taxes.addIncome" : "taxes.editIncome", bundle: #bundle))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save(another: false) }.disabled(toSave == nil)
                }
            }
            .task(id: "\(currency) \(day)") { await lookUpRate() }
            .onAppear { amountFocused = income == nil }
        }
        .presentationDetents([.medium, .large])
    }

    var day: String { FX.nbuDate(date) }

    var minor: Int? { Money.parse(amount, currency: currency, locale: locale).flatMap { $0 > 0 ? $0 : nil } }

    var toSave: (minor: Int, rate: Double)? {
        guard let minor, case .rate(let r) = rate else { return nil }
        return (minor, r)
    }

    @ViewBuilder var conversion: some View {
        switch rate {
        case .loading:
            Text("taxes.income.rateLoading", bundle: #bundle)
        case .rate(let r):
            if currency != "UAH" {
                let uah = Money.uah(Int((Double(minor ?? 0) * r).rounded())).formatted(locale: locale)
                let rateText = r.formatted(.number.precision(.fractionLength(4)).locale(locale))
                let dayText = date.formatted(.dateTime.day().month(.wide).locale(locale))
                Text("taxes.income.converted \(uah) \(rateText) \(dayText)", bundle: #bundle)
                    .monospacedDigit()
                    .fontDesign(.rounded)
            }
        case .unpublished:
            Text("taxes.income.rateUnpublished", bundle: #bundle).foregroundStyle(Color.amber)
        case .failed:
            Text("taxes.income.rateFailed", bundle: #bundle).foregroundStyle(Color.amber)
        }
    }

    func lookUpRate() async {
        rate = .loading
        do {
            let r = try await model.rate(currency, on: day)
            guard !Task.isCancelled else { return }
            rate = r.map(RateState.rate) ?? .unpublished
        } catch {
            if !Task.isCancelled { rate = .failed }
        }
    }

    func save(another: Bool) {
        guard let (minor, r) = toSave else { return }
        let (id, day, currency) = (income?.id ?? UUID().uuidString, day, currency)
        Task {
            let ok = await model.change { try $0.saveTaxIncome(id: id, day: day, amountMinor: minor, currency: currency, rate: r) }
            guard ok else { failed = true; return }
            lastCurrency = currency
            if another {
                added += 1
                amount = ""
                amountFocused = true
            } else {
                dismiss()
            }
        }
    }
}
