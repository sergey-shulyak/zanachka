import Charts
import DesignSystem
import Domain
import Store
import SwiftUI

/// One holding: current amount, value history and a way to type a new value.
struct HoldingView: View {
    let model: SavingsModel
    let id: String
    @State private var detail: HoldingDetail?
    @State private var recording = false
    @State private var settingLimit = false
    @State private var savedCount = 0
    @State private var usage: Store.HoldingUsage?
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WalletList {
            if let d = detail {
                WalletSection {
                    if let coin = Image.coin(d.holding.currency) {
                        coin
                            .font(.largeTitle)
                            .foregroundStyle(Color.accent)
                            .frame(maxWidth: .infinity)
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .accessibilityHidden(true)
                    }
                    Text(Money(minor: own(d), currency: d.holding.currency).formatted(locale: locale))
                        .font(.amount())
                        .monospacedDigit()
                        .fontDesign(.rounded)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .foregroundStyle(own(d) < 0 ? Color.amber : Color.ink)
                        .contentTransition(.numericText(value: Double(own(d))))
                        .animation(Motion.value.unless(reduceMotion), value: own(d))
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .accessibilityLabel(own(d) < 0 ? Text("holding.owes \(Money(minor: -own(d), currency: d.holding.currency).formatted(locale: locale))", bundle: #bundle) : Text(Money(minor: own(d), currency: d.holding.currency).formatted(locale: locale)))
                    Button { recording = true } label: {
                        Label { Text("holding.record", bundle: #bundle) } icon: { Image(systemName: "pencil") }
                    }
                    if d.holding.kind == "card" {
                        Button { settingLimit = true } label: {
                            LabeledContent {
                                Text(Money(minor: d.holding.creditLimitMinor, currency: d.holding.currency).formatted(locale: locale))
                                    .monospacedDigit()
                                    .fontDesign(.rounded)
                            } label: {
                                Label { Text("holding.creditLimit", bundle: #bundle) } icon: { Image(systemName: "creditcard") }
                            }
                        }
                    }
                } footer: {
                    Text("holding.carried", bundle: #bundle)
                }
                WalletSection {
                    if d.history.count > 1 {
                        HistoryChart(history: d.history, currency: d.holding.currency)
                    }
                    ForEach(d.history) { v in
                        LabeledContent {
                            Text(Money(minor: v.minor, currency: d.holding.currency).formatted(locale: locale))
                                .monospacedDigit()
                                .fontDesign(.rounded)
                        } label: {
                            Text(v.recordedAt, format: .dateTime.day().month(.wide).year())
                        }
                    }
                } header: {
                    Text("holding.history", bundle: #bundle)
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(detail?.holding.name ?? "")
        .task {
            detail = await model.detail(id)
            usage = await model.holdingUsage(id)
        }
        .modifier(
            RenameDelete(
                name: detail?.holding.name, placeholder: Text("holding.name", bundle: #bundle), message: deleteMessage,
                rename: { name in
                    let saved = await model.renameHolding(id, to: name)
                    detail = await model.detail(id)
                    return saved
                },
                delete: { await model.deleteHolding(id) }))
        .sheet(isPresented: $recording) {
            if let d = detail {
                AmountSheet(title: Text("holding.record", bundle: #bundle), currency: d.holding.currency) { minor in
                    let saved = await model.recordValue(of: id, amountMinor: minor)
                    if saved { savedCount += 1 }
                    detail = await model.detail(id)
                    return saved
                }
            }
        }
        .sheet(isPresented: $settingLimit) {
            if let d = detail {
                AmountSheet(title: Text("holding.creditLimit", bundle: #bundle), currency: d.holding.currency) { minor in
                    let saved = await model.setCreditLimit(id, minor: minor)
                    if saved { savedCount += 1 }
                    detail = await model.detail(id)
                    return saved
                }
            }
        }
        .sensoryFeedback(.success, trigger: savedCount)
    }

    /// The typed balance is what the bank app shows, credit line included.
    private func own(_ d: HoldingDetail) -> Int { d.balanceMinor - (d.holding.kind == "card" ? d.holding.creditLimitMinor : 0) }
}

extension HoldingView {
    /// Says what goes with the holding before it is deleted.
    var deleteMessage: String {
        var lines = [String(localized: "savings.delete.history", bundle: .module)]
        if let usage, usage.entries > 0 { lines.append(String(localized: "holding.delete.entries \(usage.entries)", bundle: .module)) }
        if let usage, usage.withdrawals > 0 {
            lines.append(String(localized: "holding.delete.withdrawals \(usage.withdrawals)", bundle: .module))
        }
        return lines.joined(separator: "\n")
    }
}

/// Rename and Delete in the toolbar of a holding or investment page; deleting asks first, then closes the page.
struct RenameDelete: ViewModifier {
    let name: String?
    let placeholder: Text
    let message: String
    let rename: (String) async -> Bool
    let delete: () async -> Bool
    @State private var renaming = false
    @State private var newName = ""
    @State private var deleting = false
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String { newName.trimmingCharacters(in: .whitespaces) }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            newName = name ?? ""
                            renaming = true
                        } label: {
                            Label { Text("savings.rename", bundle: #bundle) } icon: { Image(systemName: "pencil") }
                        }
                        Button(role: .destructive) { deleting = true } label: {
                            Label { Text("savings.delete", bundle: #bundle) } icon: { Image(systemName: "trash") }
                        }
                        .tint(.red)
                    } label: {
                        Label { Text("savings.more", bundle: #bundle) } icon: { Image(systemName: "ellipsis") }
                    }
                    .disabled(name == nil)
                    // Anchored to the menu button, which the popover points at.
                    .confirmationDialog(
                        Text("savings.delete.confirm \(name ?? "")", bundle: #bundle), isPresented: $deleting, titleVisibility: .visible
                    ) {
                        Button(role: .destructive) {
                            Task { if await delete() { dismiss() } }
                        } label: {
                            Text("savings.delete.action", bundle: #bundle)
                        }
                    } message: {
                        Text(verbatim: message)
                    }
                }
            }
            .alert(Text("savings.rename", bundle: #bundle), isPresented: $renaming) {
                TextField(text: $newName) { placeholder }
                Button(role: .cancel) {}
                Button(role: .confirm) {
                    let name = trimmed
                    Task { _ = await rename(name) }
                }
                .disabled(trimmed.isEmpty)
            }
    }
}

/// Typed values as a step line: a value holds until the next one is typed.
struct HistoryChart: View {
    let history: [HoldingDetail.Value]
    let currency: String
    @Environment(\.locale) private var locale

    var body: some View {
        Chart(history) { v in
            LineMark(
                x: .value(Text("holding.chart.date", bundle: #bundle), v.recordedAt),
                y: .value(Text("holding.chart.value", bundle: #bundle), major(v.minor)))
                .interpolationMethod(.stepEnd)
                .foregroundStyle(Color.accent)
        }
        .chartXAxis {
            // Numeric dates: abbreviated Ukrainian months still truncate at the capped size.
            AxisMarks(values: .automatic(desiredCount: 3)) {
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: .dateTime.day().month(.defaultDigits).locale(locale))
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let y = value.as(Double.self) {
                        Text(y.formatted(.number.notation(.compactName).locale(locale)))
                    }
                }
            }
        }
        .frame(height: 140)
        // Axis labels stop growing so they don't stack; Audio Graph carries the values.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.vertical, 8)
        .accessibilityChartDescriptor(HistoryDescriptor(history: history, currency: currency, locale: locale))
    }

    func major(_ minor: Int) -> Double {
        (Money(minor: minor, currency: currency).decimal as NSDecimalNumber).doubleValue
    }
}

struct HistoryDescriptor: AXChartDescriptorRepresentable {
    let history: [HoldingDetail.Value]
    let currency: String
    let locale: Locale

    func makeChartDescriptor() -> AXChartDescriptor {
        let dates = history.map(\.recordedAt)
        let values = history.map { (Money(minor: $0.minor, currency: currency).decimal as NSDecimalNumber).doubleValue }
        let x = AXNumericDataAxisDescriptor(
            title: String(localized: "holding.chart.date", bundle: .module),
            range: (dates.min() ?? .now).timeIntervalSince1970...(dates.max() ?? .now).timeIntervalSince1970,
            gridlinePositions: []
        ) { Date(timeIntervalSince1970: $0).formatted(.dateTime.day().month(.wide).year().locale(locale)) }
        let y = AXNumericDataAxisDescriptor(
            title: String(localized: "holding.chart.value", bundle: .module),
            range: (values.min() ?? 0)...(values.max() ?? 0),
            gridlinePositions: []
        ) { $0.formatted(.number.locale(locale)) }
        let series = AXDataSeriesDescriptor(
            name: String(localized: "holding.history", bundle: .module),
            isContinuous: true,
            dataPoints: zip(dates, values).map { .init(x: $0.timeIntervalSince1970, y: $1) })
        return AXChartDescriptor(
            title: String(localized: "holding.history", bundle: .module),
            summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
    }
}

/// Types one amount in a currency.
struct AmountSheet: View {
    let title: Text
    let currency: String
    /// Returns false when the value could not be saved; the sheet then stays open.
    let onSave: (Int) async -> Bool
    @State private var text = ""
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            Form {
                AmountEntry(Text("holding.amount", bundle: #bundle), text: $text, currency: currency)
                if failed { Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardButton(isDirty: !text.isEmpty) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        guard let minor = Money.parse(text, currency: currency, locale: locale) else { return }
                        Task { if await onSave(minor) { dismiss() } else { failed = true } }
                    }
                    .disabled(Money.parse(text, currency: currency, locale: locale) == nil)
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled(!text.isEmpty)
    }
}

struct AddHoldingSheet: View {
    let model: SavingsModel
    let kind: String
    let coin: Bool
    private let currencies: [String]
    @State private var name = ""
    @State private var currency: String
    @State private var amount = ""
    @State private var limit = ""
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: SavingsModel, kind: String = "cash", coin: Bool = false) {
        self.model = model
        self.kind = kind
        self.coin = coin
        currencies = kind == "card" ? holdingCurrencies : holdingCurrencies.filter { Money.coins.contains($0) == coin }
        _currency = State(initialValue: currencies[0])
    }

    var body: some View {
        NavigationStack {
            WalletForm {
                TextField(text: $name) { Text(coin ? "holding.coin.name" : "holding.name", bundle: #bundle) }
                Picker(selection: $currency) {
                    ForEach(currencies, id: \.self) { Text(verbatim: Money.pickerName($0, locale: locale)) }
                } label: {
                    Text(coin ? "holding.coin" : kind == "card" ? "holding.currency" : "holding.money", bundle: #bundle)
                }
                .pickerStyle(navigationLinkAt: typeSize)
                AmountRow(Text("holding.amount", bundle: #bundle), text: $amount, currency: currency)
                if kind == "card" {
                    AmountRow(Text("holding.creditLimit", bundle: #bundle), text: $limit, currency: currency)
                }
                if failed { Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
            .navigationTitle(Text(kind == "card" ? "savings.card.add" : coin ? "savings.crypto.add" : "savings.holding.add", bundle: #bundle))
            .inlineTitleAtAccessibilitySizes()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardButton(isDirty: isDirty) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        let minor = Money.parse(amount, currency: currency, locale: locale) ?? 0
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        Task {
                            let limitMinor = kind == "card" ? Money.parse(limit, currency: currency, locale: locale) ?? 0 : 0
                            if await model.addHolding(name: trimmed, currency: currency, amountMinor: minor, kind: kind, creditLimitMinor: limitMinor) { dismiss() } else { failed = true }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || Money.isInvalid(amount, currency: currency, locale: locale) || (kind == "card" && Money.isInvalid(limit, currency: currency, locale: locale)))
                }
            }
        }
        .interactiveDismissDisabled(isDirty)
    }

    var isDirty: Bool { !name.isEmpty || !amount.isEmpty || !limit.isEmpty || currency != currencies[0] }
}
