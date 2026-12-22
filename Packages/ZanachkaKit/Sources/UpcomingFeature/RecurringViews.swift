import DesignSystem
import Domain
import Store
import SwiftUI

/// A recurring payment on the timeline: tap opens it; swipe, the context menu and VoiceOver mark it paid or not a regular payment.
struct RecurringLink: View {
    let model: UpcomingModel
    let item: UpcomingOverview.Item
    let month: MonthKey
    /// Off for next month's rows: "paid" applies to this month only.
    var actions = true

    var body: some View {
        let link = NavigationLink(value: UpcomingRoute.payment(item.key)) { UpcomingRow(item: item, month: month) }
        if actions {
            link
                .swipeActions(edge: .leading) { RecurringPaidButton(model: model, item: item) }
                .swipeActions(edge: .trailing) { ignoreButton }
                .contextMenu {
                    RecurringPaidButton(model: model, item: item)
                    ignoreButton
                }
                .accessibilityActions {
                    RecurringPaidButton(model: model, item: item)
                    ignoreButton
                }
        } else {
            link
        }
    }

    var ignoreButton: some View {
        Button(role: .destructive) { Task { await model.ignoreRecurring(item) } } label: {
            Label { Text("upcoming.ignore", bundle: #bundle) } icon: { Image(systemName: "xmark.circle") }
        }
        .tint(.red)
    }
}

/// "Mark as paid" or, once paid, "Not paid".
struct RecurringPaidButton: View {
    let model: UpcomingModel
    let item: UpcomingOverview.Item
    /// On the detail page: words wrap whole at accessibility sizes; swipe and menus need a plain label.
    var page = false

    var body: some View {
        if item.status == .paid {
            Button { Task { await model.markRecurring(item, paid: false) } } label: {
                PageLabel(key: "upcoming.notPaid", symbol: "arrow.uturn.backward", page: page)
            }
            .tint(Color.ink)
        } else {
            Button { Task { await model.markRecurring(item, paid: true) } } label: {
                PageLabel(key: "upcoming.markPaid", symbol: "checkmark.circle", page: page)
            }
            .tint(Color.accent)
        }
    }
}

/// A button label; on the detail page at accessibility sizes it drops the icon and never breaks or hyphenates a word.
private struct PageLabel: View {
    let key: String
    let symbol: String
    let page: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if page, typeSize.isAccessibilitySize {
            WholeWords(String(localized: String.LocalizationValue(key), bundle: .module))
        } else {
            Label { Text(LocalizedStringKey(key), bundle: #bundle) } icon: { Image(systemName: symbol) }
        }
    }
}

/// "Paid, due 12 December", "Due 12 December" or, in amber, "Not paid yet, was due 12 December".
struct RecurringStatusLine: View {
    let item: UpcomingOverview.Item
    let month: MonthKey
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    var body: some View {
        Group {
            switch item.status {
            case .paid: Text("upcoming.paid \(date)", bundle: #bundle)
            case .due: Text("upcoming.due \(date)", bundle: #bundle)
            case .late: Text("upcoming.late \(date)", bundle: #bundle).foregroundStyle(Color.amber)
            }
        }
        .foregroundStyle(Color.textSecondary)
    }

    var date: String {
        let d = calendar.date(from: DateComponents(year: month.year, month: month.month, day: item.day)) ?? Date()
        return d.formatted(.dateTime.day().month(.wide).locale(locale))
    }
}

/// One recurring payment: its amount and day, paid or not this month, and its last payments.
struct RecurringDetailView: View {
    let model: UpcomingModel
    let key: String
    @State private var history: [OutRow] = []
    @State private var editing = false
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var item: UpcomingOverview.Item? { model.overview?.items.first { $0.key == key } }

    var body: some View {
        WalletList {
            if let item, let month = model.overview?.month {
                Section {
                    VStack(spacing: 4) {
                        Text(Money(minor: item.ownMinor, currency: item.currency).formatted(locale: locale))
                            .font(.amount())
                            .monospacedDigit()
                            .fontDesign(.rounded)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .foregroundStyle(Color.ink)
                        if item.currency != "UAH" {
                            Text(verbatim: "≈ " + Money.uah(item.amountMinor).formatted(locale: locale))
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(Color.textSecondary)
                        }
                        RecurringStatusLine(item: item, month: month).font(.footnote)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                }
                WalletSection {
                    RecurringPaidButton(model: model, item: item, page: true)
                    Button(role: .destructive) { Task { await model.ignoreRecurring(item) } } label: {
                        PageLabel(key: "upcoming.ignore", symbol: "xmark.circle", page: true)
                    }
                    // The section's accent tint would colour the icon; keep it red like the title.
                    .tint(.red)
                } footer: {
                    if model.saveFailed { Text("debts.saveFailed", bundle: #bundle).foregroundStyle(Color.amber) }
                }
                .tint(Color.accent)
                WalletSection {
                    if history.isEmpty {
                        Text("upcoming.history.empty", bundle: #bundle).foregroundStyle(Color.textSecondary)
                    }
                    ForEach(history.indices, id: \.self) { i in
                        let row = history[i]
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
                        layout {
                            Text(row.occurredAt, format: .dateTime.day().month(.wide).year())
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                            Text(Money.uah(-row.amountMinor).formatted(locale: locale))
                                .monospacedDigit()
                                .fontDesign(.rounded)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                        .foregroundStyle(Color.ink)
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("upcoming.history", bundle: #bundle)
                }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(item.map { Text(verbatim: $0.description) } ?? Text(verbatim: ""))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = true } label: { Text("debts.edit", bundle: #bundle) }
                    .disabled(item == nil)
            }
        }
        .sheet(isPresented: $editing) { if let item { RecurringEditor(model: model, editing: item) } }
        .task(id: model.overview) { history = await model.history(key) }
        .onChange(of: item == nil) { _, gone in if gone { dismiss() } }
    }
}

/// Add a monthly payment the app didn't find, or set the amount and day of one it did.
struct RecurringEditor: View {
    let model: UpcomingModel
    let editing: UpcomingOverview.Item?
    @State private var name = ""
    @State private var amount = ""
    @State private var currency = "UAH"
    @State private var day = Calendar.current.component(.day, from: Date())
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var currencies: [String] { debtCurrencies.contains(currency) ? debtCurrencies : debtCurrencies + [currency] }

    var body: some View {
        NavigationStack {
            Form {
                WalletSection {
                    // The name is what groups the bank's payments, so it stays once the payment exists.
                    TextField(text: $name) { Text("upcoming.editor.name", bundle: #bundle) }
                        .disabled(editing != nil)
                    AmountRow(Text("upcoming.editor.amount", bundle: #bundle), text: $amount, currency: currency)
                    Picker(selection: $currency) {
                        ForEach(currencies, id: \.self) { Text(verbatim: Money.pickerName($0, locale: locale)) }
                    } label: {
                        Text("debts.currency", bundle: #bundle)
                    }
                    .pickerStyle(navigationLinkAt: typeSize)
                    Picker(selection: $day) {
                        ForEach(1...31, id: \.self) { Text($0, format: .number).tag($0) }
                    } label: {
                        Text("upcoming.editor.day", bundle: #bundle)
                    }
                } footer: {
                    if failed {
                        Text("debts.saveFailed", bundle: #bundle).foregroundStyle(Color.amber)
                    } else {
                        Text("upcoming.editor.note", bundle: #bundle)
                    }
                }
            }
            .navigationTitle(Text(editing == nil ? "upcoming.editor.new" : "upcoming.editor.edit", bundle: #bundle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save() }
                        .disabled(minor == nil || trimmed.isEmpty)
                }
            }
            .task {
                guard let editing else { return }
                name = editing.description
                day = editing.day
                currency = editing.currency
                amount = Money(minor: editing.ownMinor, currency: editing.currency).decimal
                    .formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
            }
        }
    }

    var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var minor: Int? {
        Money.parse(amount, currency: currency, locale: locale).flatMap { $0 > 0 ? $0 : nil }
    }

    func save() {
        guard let minor else { return }
        let (name, day, currency) = (trimmed, day, currency)
        Task { if await model.addRecurring(name, amountMinor: minor, currency: currency, day: day) { dismiss() } else { failed = true } }
    }
}

/// "Removed “Netflix”" with Undo, at the bottom of Upcoming for a few seconds.
struct RemovedBar: View {
    let model: UpcomingModel

    var body: some View {
        if let removed = model.removed {
            HStack(spacing: 12) {
                Text("upcoming.removed \(removed.name)", bundle: #bundle)
                    .font(.subheadline)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button { Task { await model.undoRemove() } } label: {
                    Text("upcoming.undo", bundle: #bundle).fontWeight(.semibold)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassEffect(in: .capsule)
            .padding(.horizontal)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: removed.id) {
                try? await Task.sleep(for: .seconds(5))
                if model.removed?.id == removed.id { withAnimation(Motion.value) { model.removed = nil } }
            }
        }
    }
}
