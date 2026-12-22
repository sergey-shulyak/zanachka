import DesignSystem
import Domain
import Store
import SwiftUI

public struct SavingsView: View {
    let model: SavingsModel
    @State private var adding = false
    @State private var addingCoin = false
    @State private var addingCard = false
    @State private var addingInvestment = false
    @AppStorage(DisplayCurrency.key) private var storedCurrency = DisplayCurrency.uah.rawValue
    @Environment(\.locale) private var locale
    @Environment(\.features) private var features
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: SavingsModel) { self.model = model }

    public var body: some View {
        WalletList {
            if let o = model.overview {
                let currency = DisplayCurrency(stored: storedCurrency)
                let rate = o.displayRates[currency.rawValue]
                let total = currency.money(o.totalMinor, rate: rate)
                Section {
                    VStack(spacing: 4) {
                        Text("savings.headline", bundle: #bundle)
                            .font(.subheadline)
                            .foregroundStyle(Color.ink.opacity(0.85))
                        Text(total.formatted(locale: locale))
                            .font(.amount())
                            .monospacedDigit()
                            .fontDesign(.rounded)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .foregroundStyle(Color.ink)
                            .contentTransition(.numericText(value: Double(total.minor)))
                            .animation(Motion.value.unless(reduceMotion), value: total.minor)
                        if !o.investments.isEmpty {
                            Text("savings.investments.included \(currency.money(o.investmentsMinor, rate: rate).formatted(locale: locale))", bundle: #bundle)
                                .font(.footnote)
                                .monospacedDigit()
                                .fontDesign(.rounded)
                                .foregroundStyle(Color.textSecondary)
                        }
                        if currency != .uah {
                            Text(rate == nil ? "currency.note.none" : "currency.note.rate", bundle: #bundle)
                                .font(.footnote)
                                .foregroundStyle(Color.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        if o.hasUncounted {
                            Text("savings.uncounted", bundle: #bundle)
                                .font(.footnote)
                                .foregroundStyle(Color.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                }
                if model.saveFailed {
                    Section {
                        Label { Text("save.failed", bundle: #bundle) } icon: { Image(systemName: "exclamationmark.triangle") }
                            .foregroundStyle(Color.amber)
                    }
                }
                if !o.jars.isEmpty {
                    WalletSection {
                        JarShelf(jars: o.jars)
                    } header: {
                        Text("savings.jars", bundle: #bundle)
                    } footer: {
                        if o.jars.count > 1 { Text("savings.jars.relative", bundle: #bundle) }
                    }
                }
                WalletSection {
                    ForEach(o.cards) { item in
                        if item.isManualCard {
                            DetailLink(value: item.id) { ItemRow(item: item, symbol: "creditcard") }
                        } else {
                            ItemRow(item: item, symbol: cardSymbol(item.cardType))
                        }
                    }
                    Button { addingCard = true } label: {
                        Label { Text("savings.card.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
                    }
                } header: {
                    Text("savings.cards", bundle: #bundle)
                }
                WalletSection {
                    ForEach(o.holdings.filter { !Money.coins.contains($0.currency) }) { item in
                        DetailLink(value: item.id) { ItemRow(item: item, symbol: "banknote") }
                    }
                    Button { adding = true } label: {
                        Label { Text("savings.holding.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
                    }
                } header: {
                    Text("savings.holdings", bundle: #bundle)
                } footer: {
                    Text("savings.holdings.note", bundle: #bundle)
                }
                WalletSection {
                    ForEach(o.holdings.filter { Money.coins.contains($0.currency) }) { item in
                        DetailLink(value: item.id) { ItemRow(item: item, symbol: "banknote", coin: .coin(item.currency)) }
                    }
                    Button { addingCoin = true } label: {
                        Label { Text("savings.crypto.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
                    }
                } header: {
                    Text("savings.crypto", bundle: #bundle)
                } footer: {
                    Text("savings.crypto.note", bundle: #bundle)
                }
                if features.contains(.investments) {
                    WalletSection {
                        ForEach(o.investments) { item in
                            DetailLink(value: InvestmentLink(id: item.id)) {
                                ItemRow(item: item, symbol: (item.investmentKind ?? .other).symbol)
                            }
                        }
                        Button { addingInvestment = true } label: {
                            Label { Text("savings.investment.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
                        }
                    } header: {
                        Text("savings.investments", bundle: #bundle)
                    } footer: {
                        Text("savings.investments.note", bundle: #bundle)
                    }
                }
                if !o.rates.isEmpty || !o.prices.isEmpty {
                    RatesUsedSection(rates: o.rates, prices: o.prices, ratesFetchedAt: model.ratesFetchedAt)
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text("savings.title", bundle: #bundle))
        .inlineTitleAtAccessibilitySizes()
        .savingsDestinations(model: model)
        .pullToRefresh(.rates) { await model.refresh() }
        .task { await model.refresh(onlyIfStale: true) }
        .task { await model.followChanges() }
        .sheet(isPresented: $adding) { AddHoldingSheet(model: model) }
        .sheet(isPresented: $addingCoin) { AddHoldingSheet(model: model, coin: true) }
        .sheet(isPresented: $addingCard) { AddHoldingSheet(model: model, kind: "card") }
        .sheet(isPresented: $addingInvestment) { AddInvestmentSheet(model: model) }
    }
}

/// A holding or an investment by its route, pushed in compact width or shown as the detail in regular width.
public struct SavingsDestination: View {
    let route: AnyHashable
    let model: SavingsModel

    public init(route: AnyHashable, model: SavingsModel) {
        self.route = route
        self.model = model
    }

    public var body: some View {
        switch route.base {
        case let id as String: HoldingView(model: model, id: id)
        case let link as InvestmentLink: InvestmentView(model: model, id: link.id)
        default: EmptyView()
        }
    }
}

extension View {
    public func savingsDestinations(model: SavingsModel) -> some View {
        navigationDestination(for: String.self) { SavingsDestination(route: $0, model: model) }
            .navigationDestination(for: InvestmentLink.self) { SavingsDestination(route: $0, model: model) }
    }
}

/// NBU rates and coin prices behind the total, collapsed to one row with when they were fetched.
struct RatesUsedSection: View {
    let rates: [NBURate]
    let prices: [CryptoPrice]
    let ratesFetchedAt: Date?

    var body: some View {
        WalletSection {
            DisclosureGroup {
                ForEach(rates) { RateRow(rate: $0) }
                ForEach(prices) { PriceRow(price: $0) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("savings.ratesUsed", bundle: #bundle).foregroundStyle(Color.ink)
                    Group {
                        if let ratesFetchedAt {
                            Text("savings.rates.fetched \(ratesFetchedAt.formatted(.relative(presentation: .named)))", bundle: #bundle)
                        } else if !rates.isEmpty {
                            Text("savings.rates.notFetched", bundle: #bundle)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                }
            }
        } footer: {
            if let fetched = prices.map(\.fetchedAt).min() {
                Text("savings.prices.fetched \(fetched.formatted(.relative(presentation: .named)))", bundle: #bundle)
            }
        }
    }
}

/// Business and government-program cards look different from everyday ones.
func cardSymbol(_ type: String?) -> String {
    switch type {
    case "fop": "briefcase"
    case "madeInUkraine", "eAid": "building.columns"
    default: "creditcard"
    }
}

struct ItemRow: View {
    let item: SavingsOverview.Item
    let symbol: String
    /// Shown instead of `symbol`.
    var coin: Image?
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the amount moves under the name, as in DayRow.
        let tall = typeSize.isAccessibilitySize
        HStack(alignment: tall ? .top : .center, spacing: 12) {
            (coin ?? Image(systemName: symbol))
                .foregroundStyle(Color.accent)
                .frame(minWidth: 28)
                .accessibilityHidden(true)
            let layout = tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(item.name).foregroundStyle(Color.ink)
                        if item.cardType != nil && !item.isManualCard {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption)
                                .foregroundStyle(Color.textSecondary)
                                .accessibilityLabel(Text("savings.card.synced", bundle: #bundle))
                        }
                    }
                    if item.creditLimitMinor > 0 {
                        Text("holding.creditLimit.line \(Money(minor: item.creditLimitMinor, currency: item.currency).formatted(locale: locale))", bundle: #bundle)
                            .font(.caption)
                            .foregroundStyle(Color.textSecondary)
                    }
                }
                if !tall { Spacer(minLength: 0) }
                Text(Money(minor: item.minor, currency: item.currency).formatted(locale: locale))
                    .monospacedDigit()
                    .fontDesign(.rounded)
                    .foregroundStyle(item.minor < 0 ? Color.amber : Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                    .accessibilityLabel(item.minor < 0 ? Text("holding.owes \(Money(minor: -item.minor, currency: item.currency).formatted(locale: locale))", bundle: #bundle) : Text(Money(minor: item.minor, currency: item.currency).formatted(locale: locale)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Jars as glass vessels, filled relative to the fullest one; the section footer says so, so it does not read as a goal.
struct JarShelf: View {
    let jars: [SavingsOverview.Item]
    @Environment(\.locale) private var locale

    var body: some View {
        let top = max(jars.map(\.minor).max() ?? 1, 1)
        ScrollView(.horizontal) {
            HStack(alignment: .bottom, spacing: 16) {
                ForEach(jars) { jar in
                    VStack(spacing: 6) {
                        GlassJar(fill: jars.count > 1 ? Double(jar.minor) / Double(top) : 0)
                            .frame(width: 64, height: 88)
                        Text(jar.name)
                            .font(.footnote)
                            .foregroundStyle(Color.ink)
                        Text(Money(minor: jar.minor, currency: jar.currency).formatted(locale: locale))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Color.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .listRowBackground(Color.clear)
    }
}

/// Sample data plus an invented deposit, so the Investments section shows.
@MainActor private func previewModel() -> SavingsModel {
    let store = try! Store.sample()
    try! store.addInvestment(name: "Deposit", kind: .deposit, currency: "UAH", amountMinor: 2_500_000)
    return SavingsModel(store: store)
}

#Preview("Savings") {
    NavigationStack { SavingsView(model: previewModel()) }
}

#Preview("Savings, uk, largest text") {
    NavigationStack { SavingsView(model: previewModel()) }
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}

/// "1 BTC = $59,422.26": USDT shown as dollars.
struct PriceRow: View {
    let price: CryptoPrice
    @Environment(\.locale) private var locale

    var body: some View {
        LabeledContent {
            Text(price.usdt.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(2)).locale(locale)))
                .monospacedDigit()
                .fontDesign(.rounded)
                .foregroundStyle(Color.ink)
        } label: {
            HStack(spacing: 6) {
                Image.coin(price.id)?.foregroundStyle(Color.accent).accessibilityHidden(true)
                Text(verbatim: "1 \(price.id) =")
            }
        }
    }
}

/// "$1 = ₴41.5216", with the NBU date when it is not today's.
struct RateRow: View {
    let rate: NBURate
    @Environment(\.locale) private var locale

    var body: some View {
        LabeledContent {
            Text(rate.rate.formatted(.currency(code: "UAH").presentation(.narrow).precision(.fractionLength(2...4)).locale(locale)))
                .monospacedDigit()
                .fontDesign(.rounded)
                .foregroundStyle(Color.ink)
        } label: {
            Text(verbatim: "\(1.formatted(.currency(code: rate.currency).presentation(.narrow).precision(.fractionLength(0)).locale(locale))) =")
            if rate.date != FX.nbuDate(Date()), let day = try? Date(rate.date, strategy: .iso8601.year().month().day().dateSeparator(.dash)) {
                Text("savings.rates.on \(day.formatted(.dateTime.day().month()))", bundle: #bundle)
            }
        }
    }
}
