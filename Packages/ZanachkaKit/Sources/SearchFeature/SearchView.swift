import DesignSystem
import Domain
import MonthFeature
import Observation
import Store
import SwiftUI

@MainActor
@Observable
public final class SearchModel {
    public var query = ""
    /// Categories picked from the suggestions; results stay inside them.
    var tokens: [CategoryToken] = []
    public private(set) var days: [MonthOverview.Day] = []
    private(set) var categoryKeys: [String] = []
    private(set) var merchants: [String] = []
    private(set) var loaded = false
    /// The last five searches, newest first; kept for this launch only, so no merchant names are written to disk.
    private(set) var recent: [String] = []
    @ObservationIgnored let store: Store

    public init(store: Store) { self.store = store }

    var isEmpty: Bool { query.trimmingCharacters(in: .whitespaces).isEmpty && tokens.isEmpty }

    /// Category names are matched in the user's language, so the keys are picked here, not in Store.
    func search() async {
        let (text, picked) = (query, tokens)
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let keys = Set(CategoryStyle.allKeys.filter { !trimmed.isEmpty && CategoryStyle.name($0).localizedStandardContains(trimmed) })
        let only = Set(picked.map(\.key))
        let result = (try? await store.perform { try $0.search(text, categoryKeys: keys, only: only) }) ?? []
        guard text == query, picked == tokens, result != days else { return }
        days = result
    }

    func remember() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        recent = Array(([text] + recent.filter { $0.caseInsensitiveCompare(text) != .orderedSame }).prefix(5))
    }

    /// Runs the query again when rows change, e.g. after one was recategorized from the results.
    func followChanges() async {
        do {
            for try await _ in store.changes().dropFirst() { await search() }
        } catch {}
    }

    func loadSuggestions() async {
        defer { loaded = true }
        guard let found = try? await store.perform({ try $0.frequentSpending() }) else { return }
        categoryKeys = found.categoryKeys
        merchants = found.merchants
    }
}

struct CategoryToken: Identifiable, Hashable {
    let key: String
    var id: String { key }
}

private struct MonthGroup: Identifiable {
    let start: Date
    var rows: [MonthOverview.Row]
    var id: Date { start }
}

public struct SearchView: View {
    @Bindable var model: SearchModel
    /// Opens a result's receipt and runs its actions, as on Overview.
    let month: MonthModel
    @State private var action: RowAction?
    @Environment(\.calendar) private var calendar

    public init(model: SearchModel, month: MonthModel) {
        self.model = model
        self.month = month
    }

    /// Results, newest first, grouped by month.
    private var months: [MonthGroup] {
        model.days.reduce(into: []) { out, day in
            let start = calendar.dateInterval(of: .month, for: day.date)?.start ?? day.date
            if out.last?.start == start { out[out.count - 1].rows += day.rows } else { out.append(MonthGroup(start: start, rows: day.rows)) }
        }
    }

    public var body: some View {
        WalletList {
            if model.isEmpty { starters }
            // One section per month with the day in each row, so sparse days don't each take a card.
            ForEach(months) { group in
                WalletSection {
                    ForEach(group.rows) { PaymentRow(row: $0, model: month, action: $action, showsDay: true) }
                } header: {
                    Text(group.start, format: .dateTime.month(.wide).year())
                }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .overlay {
            if model.isEmpty, model.loaded, model.categoryKeys.isEmpty, model.merchants.isEmpty, model.recent.isEmpty {
                ContentUnavailableView {
                    Label { Text("search.prompt", bundle: #bundle) } icon: { Image(systemName: "magnifyingglass") }
                } description: {
                    Text("search.hint", bundle: #bundle)
                }
                .foregroundStyle(Color.textSecondary)
            } else if !model.isEmpty, model.days.isEmpty {
                if model.query.isEmpty { ContentUnavailableView.search } else { ContentUnavailableView.search(text: model.query) }
            }
        }
        .navigationTitle(Text("search.title", bundle: #bundle))
        .searchable(text: $model.query, tokens: $model.tokens) { token in
            Label(CategoryStyle.name(token.key), systemImage: CategoryStyle.symbol(token.key))
        }
        .onSubmit(of: .search) { model.remember() }
        // Opening a result also counts as a search worth keeping.
        .onChange(of: action == nil) { _, closed in if !closed { model.remember() } }
        .paymentActions($action, model: month)
        .task { await model.loadSuggestions() }
        .task { await model.followChanges() }
        .task(id: "\(model.query)|\(model.tokens.map(\.key))") {
            // Waits for a pause in typing so each keystroke does not query the store.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await model.search()
        }
    }

    /// Ways into a search, shown until there is one.
    @ViewBuilder private var starters: some View {
        if !model.recent.isEmpty {
            WalletSection {
                ForEach(model.recent, id: \.self) { text in
                    starter(Text(text), symbol: "clock.arrow.circlepath") { model.query = text }
                }
            } header: {
                Text("search.suggest.recent", bundle: #bundle)
            }
        }
        if !model.categoryKeys.isEmpty {
            WalletSection {
                ForEach(model.categoryKeys, id: \.self) { key in
                    starter(Text(CategoryStyle.name(key)), symbol: CategoryStyle.symbol(key), ink: CategoryStyle.ink(key)) {
                        model.tokens = [CategoryToken(key: key)]
                    }
                }
            } header: {
                Text("search.suggest.categories", bundle: #bundle)
            }
        }
        if !model.merchants.isEmpty {
            WalletSection {
                ForEach(model.merchants, id: \.self) { merchant in
                    starter(Text(merchant), symbol: "storefront") { model.query = merchant }
                }
            } header: {
                Text("search.suggest.merchants", bundle: #bundle)
            }
        }
    }

    private func starter(_ title: Text, symbol: String, ink: Color = .accent, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            Label { title.foregroundStyle(Color.ink) } icon: { Image(systemName: symbol).foregroundStyle(ink) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
    }
}

#Preview("Search suggestions") {
    NavigationStack { SearchView(model: SearchModel(store: try! .sample()), month: MonthModel(store: try! .sample())) }
}

#Preview("Search suggestions, uk, largest text") {
    NavigationStack { SearchView(model: SearchModel(store: try! .sample()), month: MonthModel(store: try! .sample())) }
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("Search") {
    let model = SearchModel(store: try! .sample())
    model.query = "Bakery"
    return NavigationStack { SearchView(model: model, month: MonthModel(store: model.store)) }
}
