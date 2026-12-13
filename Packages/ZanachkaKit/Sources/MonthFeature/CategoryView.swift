import Charts
import DesignSystem
import Domain
import Store
import SwiftUI

/// One category: its last 6 months as a chart, its monthly budget, then the month's rows.
struct CategoryView: View {
    let key: String
    let model: MonthModel
    @State private var detail: CategoryDetail?
    @State private var action: RowAction?
    @State private var editingBudget = false
    @AppStorage(DisplayCurrency.key) private var storedCurrency = DisplayCurrency.uah.rawValue

    var body: some View {
        let currency = DisplayCurrency(stored: storedCurrency)
        let rate = model.rate(currency, for: model.month)
        WalletList {
            if let detail {
                // First: the budget, then the months, then the payments.
                BudgetSection(
                    key: key,
                    use: detail.budgetMinor.map { BudgetUse(key: key, spentMinor: detail.history.last?.spentMinor ?? 0, budgetMinor: $0) },
                    editing: $editingBudget)
                WalletSection { CategoryChart(detail: detail, currency: currency, rate: rate) } header: { Text("month.history", bundle: #bundle) }
                if detail.days.isEmpty {
                    Section { EngravedNote { Text("categoryPage.empty", bundle: #bundle) } }
                } else {
                    // One section with the day in each row: a card per day showed about four payments a screen.
                    WalletSection {
                        ForEach(detail.days.flatMap(\.rows)) { PaymentRow(row: $0, model: model, action: $action, showsDay: true) }
                    } header: {
                        Text("categoryPage.payments", bundle: #bundle)
                    }
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text(CategoryStyle.name(key)))
        // Month's overview changes with every data change, so the page follows recategorizing and syncs.
        .task(id: model.overview) {
            if let fresh = await model.categoryDetail(key), fresh != detail { detail = fresh }
        }
        .sheet(isPresented: $editingBudget) { BudgetSheet(key: key, current: detail?.budgetMinor, model: model) }
        .paymentActions($action, model: model)
    }
}

/// Six months of one category; touching a bar shows that month's amount in the headline.
struct CategoryChart: View {
    let detail: CategoryDetail
    @State private var selected: Date?
    /// One rate for the whole page, so the total, the bars and the axis agree; budgets stay in hryvnias.
    var currency: DisplayCurrency = .uah
    var rate: Double?
    @State private var grown = false
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var shown: MonthOverview.MonthTotal? {
        if let selected {
            let month = MonthKey(selected, calendar: .current)
            if let hit = detail.history.first(where: { $0.month == month }) { return hit }
        }
        return detail.history.last
    }

    /// Chart units: major units of the display currency, or hryvnias without a rate.
    func scaled(_ uahMinor: Int) -> Double {
        let m = currency.money(uahMinor, rate: rate)
        return Double(m.minor) / pow(10, Double(Money.fractionDigits(m.currency)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let shown {
                VStack(alignment: .leading, spacing: 2) {
                    Text("categoryPage.spentIn \(shown.month.date.formatted(.dateTime.month(.wide).year().locale(locale)))", bundle: #bundle)
                        .font(.subheadline)
                        .foregroundStyle(Color.ink.opacity(0.85))
                    let amount = currency.money(shown.spentMinor, rate: rate)
                    Text(amount.formatted(locale: locale))
                        .font(.amount(.title))
                        .monospacedDigit()
                        .fontDesign(.rounded)
                        .contentTransition(.numericText(value: Double(amount.minor)))
                        .animation(Motion.value.unless(reduceMotion), value: amount.minor)
                        .foregroundStyle(Color.ink)
                }
                .accessibilityElement(children: .combine)
            }
            Chart(detail.history) { m in
                BarMark(
                    x: .value(Text("month.title", bundle: #bundle), m.month.date, unit: .month),
                    y: .value(Text("month.spent", bundle: #bundle), grown ? scaled(m.spentMinor) : 0))
                .foregroundStyle(m.month == shown?.month ? Color.accent : Color.accent.opacity(0.75))
            }
            .chartXAxis { AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month(.abbreviated).locale(locale)) } }
            .chartYScale(domain: 0...max(1, scaled(detail.history.map(\.spentMinor).max() ?? 0)))
            .chartXSelection(value: $selected)
            .accessibilityChartDescriptor(HistoryDescriptor(key: detail.key, history: detail.history, currency: currency, rate: rate, locale: locale))
            .frame(height: 180)
            // Axis labels stop growing so six months still fit; the headline and Audio Graph carry the values.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.vertical, 4)
        // Bars rise once when the page opens, then stay still.
        .onAppear {
            guard !grown else { return }
            if reduceMotion { grown = true } else { withAnimation(Motion.reveal) { grown = true } }
        }
    }
}

/// Audio Graph and VoiceOver's chart rotor: one data point per month.
struct HistoryDescriptor: AXChartDescriptorRepresentable {
    let key: String?
    let history: [MonthOverview.MonthTotal]
    var currency: DisplayCurrency = .uah
    var rate: Double?
    let locale: Locale

    func makeChartDescriptor() -> AXChartDescriptor {
        let locale = locale
        let names = history.map { $0.month.date.formatted(.dateTime.month(.wide).year().locale(locale)) }
        let code = currency.money(0, rate: rate).currency
        let unit = pow(10, Double(Money.fractionDigits(code)))
        let top = Double(currency.money(history.map(\.spentMinor).max() ?? 0, rate: rate).minor) / unit
        let x = AXCategoricalDataAxisDescriptor(title: String(localized: "month.title", bundle: .module), categoryOrder: names)
        let y = AXNumericDataAxisDescriptor(
            title: String(localized: "month.spent", bundle: .module), range: 0...max(1, top), gridlinePositions: []
        ) { Money(minor: Int(($0 * unit).rounded()), currency: code).formatted(locale: locale) }
        let title = key.map { String(localized: "categoryPage.chart \(CategoryStyle.name($0))", bundle: .module) } ?? String(localized: "month.history", bundle: .module)
        let series = AXDataSeriesDescriptor(
            name: title, isContinuous: false,
            dataPoints: zip(names, history).map { AXDataPoint(x: $0, y: Double(currency.money($1.spentMinor, rate: rate).minor) / unit) })
        return AXChartDescriptor(title: title, summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
    }
}

#Preview("Category") {
    NavigationStack {
        CategoryView(key: "groceries", model: MonthModel(store: try! .sample()))
    }
}

#Preview("Category, uk, largest text") {
    NavigationStack {
        CategoryView(key: "groceries", model: MonthModel(store: try! .sample()))
    }
    .environment(\.locale, Locale(identifier: "uk"))
    .dynamicTypeSize(.accessibility5)
}
