import DesignSystem
import Domain
import Observation
import Rates
import Store
import SwiftUI

/// The opt-in ФОП module; off until the user turns it on in Settings.
public enum FOPTaxes {
    public static let settingKey = "zanachka.fopTaxes"

    /// The nearest deadline from today on, Kyiv time.
    public static func nextDeadline(after now: Date = Date()) -> (kind: DeadlineKind, date: Date)? {
        let today = FX.nbuDate(now)
        let year = FX.kyiv.component(.year, from: now)
        return (Taxes.deadlines(year: year - 1) + Taxes.deadlines(year: year))
            .flatMap { d in [(DeadlineKind.esv, d.esv), (.declaration, d.declaration), (.payment, d.payment)] }
            .filter { $0.1 >= today }
            .min { $0.1 < $1.1 }
            .flatMap { k, day in kyivDate(day).map { (k, $0) } }
    }

    public enum DeadlineKind: Sendable { case esv, declaration, payment }

    static func kyivDate(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return FX.kyiv.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    static func quarterNumber(_ quarter: String) -> Int { Int(quarter.suffix(1)) ?? 1 }
}

@MainActor @Observable
public final class TaxesModel {
    public private(set) var year: Int
    public private(set) var data: TaxYear?
    public private(set) var failed = false
    @ObservationIgnored let store: Store
    @ObservationIgnored let rates: RatesService

    public init(store: Store, rates: RatesService? = nil, now: Date = Date()) {
        self.store = store
        self.rates = rates ?? RatesService(store: store)
        year = FX.kyiv.component(.year, from: now)
    }

    public func reload() async {
        let year = year
        do {
            let result = try await store.perform { try $0.taxYear(year) }
            if data != result { data = result }
            if failed { failed = false }
        } catch {
            failed = true
        }
    }

    func show(year: Int) async {
        self.year = year
        await reload()
    }

    /// Runs a write, then reloads; false when the write failed.
    func change(_ work: @escaping @Sendable (Store) throws -> Void) async -> Bool {
        guard (try? await store.perform(work)) != nil else { return false }
        await reload()
        return true
    }

    func rate(_ currency: String, on day: String) async throws -> Double? {
        try await rates.rate(currency, on: day)
    }
}

public struct TaxesView: View {
    let model: TaxesModel
    @State private var editingRates = false
    @State private var addingIncome = false
    @Environment(\.locale) private var locale

    public init(model: TaxesModel) { self.model = model }

    public var body: some View {
        WalletList {
            if let d = model.data {
                if d.setting.esvMonthlyMinor == 0 {
                    Section {
                        Button { editingRates = true } label: { Text("taxes.esvMissing", bundle: #bundle) }
                            .foregroundStyle(Color.amber)
                    }
                }
                Section {
                    NavigationLink {
                        IncomeListView(model: model)
                    } label: {
                        LabeledContent {
                            Text(Money.uah(d.incomes.reduce(0) { $0 + $1.uahMinor }).formatted(locale: locale))
                                .monospacedDigit()
                                .fontDesign(.rounded)
                                .foregroundStyle(Color.ink)
                        } label: {
                            Text("taxes.income", bundle: #bundle)
                            Text("taxes.income.count \(d.incomes.count)", bundle: #bundle)
                        }
                    }
                    Button { addingIncome = true } label: {
                        Label { Text("taxes.addIncome", bundle: #bundle) } icon: { Image(systemName: "plus.circle.fill") }
                    }
                }
                ForEach(Array(zip(d.quarters, d.deadlines)), id: \.0.id) { q, deadlines in
                    QuarterSection(model: model, quarter: q, deadlines: deadlines)
                }
            } else if model.failed {
                ContentUnavailableView {
                    Text("taxes.loadFailed", bundle: #bundle)
                } actions: {
                    Button { Task { await model.reload() } } label: { Text("taxes.retry", bundle: #bundle) }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color.onAccent)
                        .tint(Color.accent)
                }
                .listRowBackground(Color.clear)
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text("taxes.title", bundle: #bundle))
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack {
                    Button { Task { await model.show(year: model.year - 1) } } label: {
                        Label { Text("taxes.previousYear", bundle: #bundle) } icon: { Image(systemName: "chevron.left") }
                    }
                    .labelStyle(.iconOnly)
                    Text(verbatim: String(model.year)).font(.headline).monospacedDigit()
                    Button { Task { await model.show(year: model.year + 1) } } label: {
                        Label { Text("taxes.nextYear", bundle: #bundle) } icon: { Image(systemName: "chevron.right") }
                    }
                    .labelStyle(.iconOnly)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { editingRates = true } label: {
                    Label { Text("taxes.rates", bundle: #bundle) } icon: { Image(systemName: "percent") }
                }
            }
        }
        .task { await model.reload() }
        .sheet(isPresented: $editingRates) {
            if let d = model.data { RatesSheet(model: model, setting: d.setting) }
        }
        .sheet(isPresented: $addingIncome) { IncomeSheet(model: model, income: nil) }
    }
}

struct QuarterSection: View {
    let model: TaxesModel
    let quarter: Taxes.Quarter
    let deadlines: Taxes.Deadlines
    @Environment(\.locale) private var locale

    var body: some View {
        WalletSection {
            LabeledContent {
                Text(Money.uah(quarter.income).formatted(locale: locale)).monospacedDigit().foregroundStyle(Color.ink)
            } label: {
                Text("taxes.income", bundle: #bundle)
            }
            ForEach(quarter.taxes, id: \.type) { line in
                NavigationLink {
                    PaymentDetailsView(model: model, quarter: quarter.quarter, type: line.type)
                } label: {
                    LabeledContent {
                        Text(Money.uah(line.due).formatted(locale: locale)).monospacedDigit().foregroundStyle(Color.ink)
                    } label: {
                        TaxName(type: line.type)
                        LineStatus(line: line)
                    }
                }
            }
        } header: {
            Text("taxes.quarter \(FOPTaxes.quarterNumber(quarter.quarter))", bundle: #bundle)
        } footer: {
            VStack(alignment: .leading, spacing: 2) {
                Text("taxes.deadline.esv \(day(deadlines.esv))", bundle: #bundle)
                Text("taxes.deadline.declaration \(day(deadlines.declaration))", bundle: #bundle)
                Text("taxes.deadline.payment \(day(deadlines.payment))", bundle: #bundle)
            }
        }
    }

    func day(_ iso: String) -> String {
        FOPTaxes.kyivDate(iso)?.formatted(.dateTime.day().month(.wide).year().locale(locale)) ?? iso
    }
}

struct LineStatus: View {
    let line: Taxes.Line
    @Environment(\.locale) private var locale

    var body: some View {
        if line.paid == 0 {
            EmptyView()
        } else if line.diff < 0 {
            Text("taxes.underpaid \(money(line.paid)) \(money(-line.diff))", bundle: #bundle).foregroundStyle(Color.amber)
        } else if line.diff > 0 {
            Text("taxes.overpaid \(money(line.paid)) \(money(line.diff))", bundle: #bundle)
        } else {
            Text("taxes.paidInFull", bundle: #bundle)
        }
    }

    func money(_ minor: Int) -> String { Money.uah(minor).formatted(locale: locale) }
}

struct TaxName: View {
    let type: Taxes.TaxType
    var body: some View {
        switch type {
        case .ep: Text("taxes.type.ep", bundle: #bundle)
        case .vz: Text("taxes.type.vz", bundle: #bundle)
        case .esv: Text("taxes.type.esv", bundle: #bundle)
        }
    }
}

struct RatesSheet: View {
    let model: TaxesModel
    @State private var ep: String
    @State private var vz: String
    @State private var esv: String
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    init(model: TaxesModel, setting: Taxes.Setting) {
        self.model = model
        _ep = State(initialValue: Self.percent(setting.epRate))
        _vz = State(initialValue: Self.percent(setting.vzRate))
        _esv = State(initialValue: setting.esvMonthlyMinor == 0 ? "" : (Decimal(setting.esvMonthlyMinor) / 100).formatted(.number.grouping(.never)))
    }

    var body: some View {
        NavigationStack {
            Form {
                WalletSection {
                    field("taxes.rates.ep", $ep)
                    field("taxes.rates.vz", $vz)
                    field("taxes.rates.esv", $esv)
                } footer: {
                    Text("taxes.rates.footer \(String(model.year))", bundle: #bundle)
                }
                if failed { Text("taxes.saveFailed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
            .navigationTitle(Text("taxes.rates", bundle: #bundle))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        guard let s = setting else { return }
                        let year = model.year
                        Task { if await model.change({ try $0.saveTaxSetting(s, year: year) }) { dismiss() } else { failed = true } }
                    }
                    .disabled(setting == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    var setting: Taxes.Setting? {
        guard let e = rate(ep), let v = rate(vz), let m = Money.parse(esv, currency: "UAH", locale: locale) else { return nil }
        return Taxes.Setting(epRate: e, vzRate: v, esvMonthlyMinor: m)
    }

    func rate(_ text: String) -> Double? {
        guard let d = try? Decimal(text.trimmingCharacters(in: .whitespaces), format: .number.locale(locale)), d >= 0, d <= 100 else {
            return nil
        }
        return NSDecimalNumber(decimal: d / 100).doubleValue
    }

    static func percent(_ rate: Double) -> String {
        (rate * 100).formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    func field(_ key: String, _ text: Binding<String>) -> some View {
        LabeledContent {
            TextField(text: text) { Text(LocalizedStringKey(key), bundle: #bundle) }
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                    .keyboardType(.decimalPad)
                #endif
        } label: {
            Text(LocalizedStringKey(key), bundle: #bundle)
        }
    }
}

#Preview("Taxes") {
    NavigationStack { TaxesView(model: TaxesModel(store: try! .sample())) }
}

#Preview("Taxes, uk, largest text") {
    NavigationStack { TaxesView(model: TaxesModel(store: try! .sample())) }
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}
