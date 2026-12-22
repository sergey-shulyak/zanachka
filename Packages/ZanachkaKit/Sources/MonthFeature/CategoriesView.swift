import DesignSystem
import Domain
import Store
import SwiftUI

public struct CategoriesRoute: Hashable {
    public init() {}
}

/// A sidebar tab's first page: one category of the shown month, or all of them with nil.
public struct CategoriesTab: View {
    let model: MonthModel
    let key: String?
    @Namespace private var namespace

    public init(model: MonthModel, key: String? = nil) {
        self.model = model
        self.key = key
    }

    public var body: some View {
        Group {
            if let key {
                CategoryView(key: key, model: model)
            } else {
                CategoriesView(model: model, namespace: namespace)
            }
        }
        .monthDestinations(model: model, namespace: namespace)
    }
}

/// Every category of the month, most spent first; each opens its category page.
struct CategoriesView: View {
    let model: MonthModel
    let namespace: Namespace.ID
    @State private var editingBudget = false
    @AppStorage(DisplayCurrency.key) private var storedCurrency = DisplayCurrency.uah.rawValue

    var body: some View {
        let currency = DisplayCurrency(stored: storedCurrency)
        let rate = model.rate(currency, for: model.month)
        WalletList {
            ForEach(model.overview?.categories ?? []) { c in
                DetailLink(value: CategoryRoute(key: c.key)) { CategoryTotalRow(total: c, currency: currency, rate: rate) }
                    .accessibilityHint(Text("categoryPage.hint", bundle: #bundle))
                    .matchedTransitionSource(id: c.key, in: namespace)
            }
            if let overview = model.overview { BudgetSection(key: nil, use: overview.totalBudget, editing: $editingBudget) }
            Section {
                DetailLink(value: RulesRoute()) {
                    Label { Text("rules.title", bundle: #bundle).foregroundStyle(Color.ink) } icon: { Image(systemName: "pin") }
                }
            }
        }
        .sheet(isPresented: $editingBudget) { BudgetSheet(key: nil, current: model.overview?.totalBudget?.budgetMinor, model: model) }
        .navigationTitle(Text("month.categories", bundle: #bundle))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                DetailLink(value: CustomCategoriesRoute()) {
                    Text("categories.editList", bundle: #bundle)
                }
            }
        }
    }
}

struct RulesRoute: Hashable {}

/// Every "Always put X in Y" rule: tap to pick another category, swipe to delete.
struct RulesView: View {
    let model: MonthModel
    @State private var rules: [CategoryRule]?
    @State private var changing: CategoryRule?

    var body: some View {
        let rules = rules ?? []
        WalletList {
            // In the list rather than an overlay, so the note scrolls at large text sizes.
            if self.rules?.isEmpty == true {
                ContentUnavailableView {
                    Label { Text("rules.empty", bundle: #bundle) } icon: { Image(systemName: "pin") }
                } description: {
                    Text("rules.empty.note", bundle: #bundle)
                }
                .listRowBackground(Color.clear)
            }
            if !rules.isEmpty {
                WalletSection {
                    ForEach(rules) { rule in
                        Button { changing = rule } label: { RuleRow(rule: rule) }
                            .swipeActions {
                                Button(role: .destructive) { delete(rule) } label: { Text("categories.delete", bundle: #bundle) }
                                    .tint(.red)
                            }
                            .accessibilityAction(named: Text("categories.delete", bundle: #bundle)) { delete(rule) }
                    }
                } footer: {
                    Text("rules.footer", bundle: #bundle)
                }
            }
        }
        .navigationTitle(Text("rules.title", bundle: #bundle))
        .inlineTitleAtAccessibilitySizes()
        .task { await load() }
        .sheet(item: $changing) { rule in
            CategoryPicker(selected: rule.categoryKey, create: { await model.addCategory($0) }) { key in
                Task {
                    await model.changeRule(rule, to: key)
                    await load()
                }
            }
        }
    }

    private func load() async {
        rules = await model.rules().sorted { $0.merchant.localizedStandardCompare($1.merchant) == .orderedAscending }
    }

    private func delete(_ rule: CategoryRule) {
        withAnimation(Motion.value) { rules?.removeAll { $0.id == rule.id } }
        Task { await model.deleteRule(rule.id) }
    }
}

/// The merchant over the category its payments go to.
struct RuleRow: View {
    let rule: CategoryRule

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: rule.merchant).foregroundStyle(Color.ink)
            Label {
                Text(CategoryStyle.name(rule.categoryKey)).foregroundStyle(Color.textSecondary)
            } icon: {
                Image(systemName: CategoryStyle.symbol(rule.categoryKey)).foregroundStyle(CategoryStyle.ink(rule.categoryKey))
            }
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("rules.row \(rule.merchant) \(CategoryStyle.name(rule.categoryKey))", bundle: #bundle))
    }
}

/// The Month list's categories rows: the three largest, each its own link, then one row for the full list.
struct TopCategories: View {
    let categories: [MonthOverview.CategoryTotal]
    let namespace: Namespace.ID
    var currency: DisplayCurrency = .uah
    var rate: Double?

    var body: some View {
        ForEach(categories.prefix(3)) { c in
            DetailLink(value: CategoryRoute(key: c.key)) { CategoryTotalRow(total: c, currency: currency, rate: rate) }
                .accessibilityHint(Text("categoryPage.hint", bundle: #bundle))
                .matchedTransitionSource(id: c.key, in: namespace)
        }
        DetailLink(value: CategoriesRoute()) {
            LabeledContent {
                Text(categories.count, format: .number)
            } label: {
                Text("month.categories.all", bundle: #bundle)
            }
        }
        .accessibilityHint(Text("categories.hint", bundle: #bundle))
    }
}

/// A category's spending; with a budget, its share under the amount, both amber from 80%.
struct CategoryTotalRow: View {
    let total: MonthOverview.CategoryTotal
    /// The amount is shown in this currency at `rate`; the budget share is computed from hryvnias.
    var currency: DisplayCurrency = .uah
    var rate: Double?
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        let use = total.budgetMinor.map { BudgetUse(key: total.key, spentMinor: total.spentMinor, budgetMinor: $0) }
        let warn = (use?.level ?? .fine) != .fine
        layout {
            Label {
                Text(CategoryStyle.name(total.key)).foregroundStyle(Color.ink)
            } icon: {
                Image(systemName: CategoryStyle.symbol(total.key)).foregroundStyle(CategoryStyle.ink(total.key))
            }
            Spacer(minLength: 8)
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                Text(currency.money(total.spentMinor, rate: rate).formatted(locale: locale))
                    .font(.amount(.body))
                    .monospacedDigit()
                    .fontDesign(.rounded)
                    .foregroundStyle(warn ? Color.amber : Color.ink)
                if let use {
                    Text("budget.share \((Double(use.percent) / 100).formatted(.percent.locale(locale)))", bundle: #bundle)
                        .font(.caption)
                        .monospacedDigit()
                        .fontDesign(.rounded)
                        .foregroundStyle(warn ? Color.amber : Color.ink.opacity(0.85))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Categories") {
    @Previewable @Namespace var namespace
    let model = MonthModel(store: try! .sample())
    NavigationStack {
        CategoriesView(model: model, namespace: namespace)
            .task { await model.reload() }
    }
}

#Preview("Rules") {
    let model = MonthModel(store: try! .sample())
    NavigationStack { RulesView(model: model) }
}

#Preview("Top categories, uk, largest text") {
    @Previewable @Namespace var namespace
    NavigationStack {
        List {
            TopCategories(categories: (try? Store.sample().monthOverview(MonthKey(Date(), calendar: .current)).categories) ?? [], namespace: namespace)
        }
    }
    .environment(\.locale, Locale(identifier: "uk"))
    .dynamicTypeSize(.accessibility5)
}
