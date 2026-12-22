import DesignSystem
import Domain
import Observation
import Store
import SwiftUI
import TaxesFeature

@MainActor @Observable
public final class UpcomingModel {
    public private(set) var overview: UpcomingOverview?
    public private(set) var paidCount = 0
    public private(set) var debts: DebtsOverview?
    /// Payments and dated debts of the month, by day.
    public private(set) var timeline: [TimelineEntry] = []
    /// Next month's payments as expected from this month's, and debts due then.
    public private(set) var next: [TimelineEntry] = []
    public private(set) var saveFailed = false
    /// The payment just removed from Upcoming; Undo shows for a few seconds while it is set.
    var removed: RecurringMark?
    @ObservationIgnored let store: Store
    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored let remindsOfDebts: Bool
    /// Hidden debts send no reminders.
    @ObservationIgnored private var showsDebts = true
    /// Kept so the taxes page keeps its year and data while Upcoming redraws.
    @ObservationIgnored private(set) lazy var taxes = TaxesModel(store: store)

    /// `remindsOfDebts` schedules the due-day notifications; off for fixtures and previews.
    public init(store: Store, calendar: Calendar = .current, remindsOfDebts: Bool = false) {
        self.store = store
        self.calendar = calendar
        self.remindsOfDebts = remindsOfDebts
    }

    /// Drops or restores the reminders, also while the tab itself is hidden.
    public func showDebts(_ shown: Bool) async {
        guard showsDebts != shown else { return }
        showsDebts = shown
        await reload()
    }

    /// Reloads when the database changes, including rows iCloud brings in; ends with the view.
    func followChanges() async {
        do {
            for try await _ in store.changes().dropFirst() { await reload() }
        } catch {}
    }

    public func reload() async {
        let calendar = calendar
        let result = try? await store.perform { try $0.upcoming(MonthKey(Date(), calendar: calendar), calendar: calendar) }
        let debts = try? await store.perform { try $0.debts(calendar: calendar) }
        if let result, overview != result {
            overview = result
            paidCount = result.items.count { $0.status == .paid }
        }
        if let debts, self.debts != debts { self.debts = debts }
        if let o = overview {
            let merged = TimelineEntry.merge(o.items)
            if timeline != merged { timeline = merged }
            let month = o.month.shifted(1)
            let days = calendar.range(of: .day, in: .month, for: month.interval(in: calendar).start)?.count ?? 31
            let expected = o.items.map { item in
                var p = item
                p.paidMinor = 0
                p.status = .due
                p.day = min(p.day, days)
                return p
            }
            let ahead = TimelineEntry.merge(expected)
            if next != ahead { next = ahead }
        }
        // Debts may arrive from iCloud, so the reminders follow every reload.
        if remindsOfDebts, let debts { await DebtReminders.reschedule(showsDebts ? debts.open : [], today: Date(), calendar: calendar) }
    }

    /// Saves, then reloads; false when the database refused the change.
    private func write(_ work: @escaping @Sendable (Store) throws -> Void) async -> Bool {
        do {
            try await store.perform(work)
            saveFailed = false
        } catch {
            saveFailed = true
        }
        await reload()
        return !saveFailed
    }

    func addDebt(_ direction: DebtDirection, name: String, amountMinor: Int, currency: String, dueDay: String?) async -> Bool {
        if remindsOfDebts, dueDay != nil { await DebtReminders.requestPermission() }
        return await write { _ = try $0.addDebt(direction, name: name, amountMinor: amountMinor, currency: currency, dueDay: dueDay) }
    }

    func updateDebt(_ id: String, direction: DebtDirection, name: String, amountMinor: Int, currency: String, dueDay: String?) async -> Bool {
        if remindsOfDebts, dueDay != nil { await DebtReminders.requestPermission() }
        return await write { try $0.updateDebt(id, direction: direction, name: name, amountMinor: amountMinor, currency: currency, dueDay: dueDay) }
    }

    func deleteDebt(_ id: String) async -> Bool {
        await write { try $0.deleteDebt(id) }
    }

    @discardableResult
    func setPaid(_ id: String, _ paid: Bool) async -> Bool {
        await write { try $0.setPaid(id, paid) }
    }

    /// "Mark as paid" or "Not paid" for this month.
    @discardableResult
    func markRecurring(_ item: UpcomingOverview.Item, paid: Bool) async -> Bool {
        guard let month = overview?.month else { return false }
        let name = item.description
        return await write { try $0.markRecurring(name, paid: paid, in: month) }
    }

    func ignoreRecurring(_ item: UpcomingOverview.Item) async {
        let name = item.description
        do {
            removed = try await store.perform { try $0.ignoreRecurring(name) }
            saveFailed = false
        } catch {
            saveFailed = true
        }
        await reload()
    }

    func undoRemove() async {
        guard let before = removed else { return }
        removed = nil
        _ = await write { try $0.restoreRecurring(before) }
    }

    func addRecurring(_ name: String, amountMinor: Int, currency: String, day: Int) async -> Bool {
        await write { try $0.addRecurring(name, amountMinor: amountMinor, currency: currency, day: day) }
    }

    func history(_ key: String) async -> [OutRow] {
        (try? await store.perform { try $0.recurringHistory(key) }) ?? []
    }

    func addRepayment(to id: String, amountMinor: Int, at date: Date) async -> Bool {
        await write { _ = try $0.addRepayment(to: id, amountMinor: amountMinor, at: date) }
    }

    @discardableResult
    func deleteRepayment(_ id: String) async -> Bool {
        await write { try $0.deleteRepayment(id) }
    }
}

/// Upcoming's pushed pages, as values so a widget or notification link can return to the list.
enum UpcomingRoute: Hashable {
    /// A recurring payment, by merchant key.
    case payment(String)
    case debt(String)
    case paidDebts
    case taxes
}

/// An Upcoming page by its route, pushed in compact width or shown as the detail in regular width.
public struct UpcomingDestination: View {
    let route: AnyHashable
    let model: UpcomingModel

    public init(route: AnyHashable, model: UpcomingModel) {
        self.route = route
        self.model = model
    }

    public var body: some View {
        switch route.base as? UpcomingRoute {
        case .payment(let key): RecurringDetailView(model: model, key: key)
        case .debt(let id): DebtDetailView(model: model, id: id)
        case .paidDebts: PaidDebtsView(model: model)
        case .taxes: TaxesView(model: model.taxes)
        case nil: EmptyView()
        }
    }
}

extension View {
    public func upcomingDestinations(model: UpcomingModel) -> some View {
        navigationDestination(for: UpcomingRoute.self) { UpcomingDestination(route: $0, model: model) }
    }
}

public struct UpcomingView: View {
    let model: UpcomingModel
    let sync: (any SyncSource)?
    @Environment(\.features) private var features
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var adding = false
    /// Next month starts folded; the current one is what needs attention.
    @State private var showsNext = false

    public init(model: UpcomingModel, sync: (any SyncSource)? = nil) {
        self.model = model
        self.sync = sync
    }

    public var body: some View {
        ScrollViewReader { proxy in
            list(proxy)
        }
    }

    private func list(_ proxy: ScrollViewProxy) -> some View {
        WalletList {
            if let o = model.overview {
                Section {
                    VStack(spacing: 4) {
                        Text("upcoming.remaining", bundle: #bundle)
                            .font(.subheadline)
                            .foregroundStyle(Color.ink.opacity(0.85))
                        Text(Money.uah(o.remainingMinor).formatted(locale: locale))
                            .font(.amount())
                            .monospacedDigit()
                            .fontDesign(.rounded)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .foregroundStyle(Color.ink)
                            .contentTransition(.numericText(value: Double(o.remainingMinor)))
                            .animation(Motion.value.unless(reduceMotion), value: o.remainingMinor)
                        if !o.items.isEmpty {
                            Text("upcoming.paidCount \(model.paidCount) \(o.items.count)", bundle: #bundle)
                                .font(.footnote)
                                .foregroundStyle(Color.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                }
                // Its own section, so the strip gets the section's rounded corners at the top too.
                Section {
                    CalendarStrip(
                        days: daysIn(o.month),
                        today: calendar.component(.day, from: Date()),
                        marks: marks(model.timeline),
                        labels: labels(o.month, model.timeline),
                        onSelect: { day in
                            guard let first = model.timeline.first(where: { $0.day == day }) else { return }
                            withAnimation(Motion.quick.unless(reduceMotion)) { proxy.scrollTo(first.id, anchor: .top) }
                        })
                        .listRowInsets(EdgeInsets())
                }
                if features.contains(.taxes) {
                    Section { TaxesRow() }
                }
                if features.contains(.debts) { DebtsSections(model: model) }
                if model.timeline.isEmpty {
                    Section {
                        ContentUnavailableView {
                            // Without a bank nothing recurs; only dated debts fill the timeline.
                            Text(sync?.hasBank == false ? "upcoming.empty.manual" : "upcoming.empty", bundle: #bundle)
                        } description: {
                            Text(sync?.hasBank != false ? "upcoming.empty.note" : features.contains(.debts) ? "upcoming.empty.manual.note" : "upcoming.empty.manual.noDebts", bundle: #bundle)
                        }
                        addButton
                    }
                } else {
                    Section {
                        ForEach(model.timeline) { entry in
                            switch entry {
                            case .payment(let item): RecurringLink(model: model, item: item, month: o.month).id(entry.id)
                            }
                        }
                        addButton
                    }
                }
                if !model.next.isEmpty {
                    let month = o.month.shifted(1)
                    WalletSection {
                        if showsNext {
                            ForEach(model.next) { entry in
                                switch entry {
                                case .payment(let item): RecurringLink(model: model, item: item, month: month, actions: false)
                                }
                            }
                        }
                    } header: {
                        Button {
                            withAnimation(Motion.quick.unless(reduceMotion)) { showsNext.toggle() }
                        } label: {
                            HStack {
                                Text(month.interval(in: calendar).start, format: .dateTime.month(.wide).year())
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .rotationEffect(.degrees(showsNext ? 90 : 0))
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(Text(showsNext ? "upcoming.next.expanded" : "upcoming.next.collapsed", bundle: #bundle))
                    }
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text("upcoming.title", bundle: #bundle))
        .safeAreaInset(edge: .bottom) { RemovedBar(model: model) }
        .animation(Motion.value, value: model.removed?.id)
        .bankPull(sync)
        .upcomingDestinations(model: model)
        .sheet(isPresented: $adding) { RecurringEditor(model: model, editing: nil) }
        // Also when a sync starts and ends, so a pull here shows what it brought.
        .task(id: sync?.syncProgress == nil) { await model.reload() }
        .task { await model.followChanges() }
    }

    var addButton: some View {
        Button { adding = true } label: {
            Label { Text("upcoming.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
        }
        .tint(Color.accent)
    }

    func daysIn(_ month: MonthKey) -> Int {
        calendar.range(of: .day, in: .month, for: month.interval(in: calendar).start)?.count ?? 30
    }

    /// One dot per status present on the day: late, due, paid.
    func marks(_ items: [TimelineEntry]) -> [Int: [DayMark]] {
        let order: [Recurring.Status] = [.late, .due, .paid]
        return Dictionary(grouping: items, by: \.day).mapValues { day in
            order.filter { s in day.contains { $0.status == s } }.map(mark)
        }
    }

    /// "12 March: Netflix, paid and Rent, due" for VoiceOver.
    func labels(_ month: MonthKey, _ entries: [TimelineEntry]) -> [Int: Text] {
        Dictionary(grouping: entries, by: \.day).reduce(into: [:]) { out, entry in
            let (day, items) = entry
            let date = (calendar.date(from: DateComponents(year: month.year, month: month.month, day: day)) ?? Date())
                .formatted(.dateTime.day().month(.wide).locale(locale))
            let list = items.map { entry in
                switch entry {
                case .payment(let item):
                    switch item.status {
                    case .paid: String(localized: "upcoming.day.paid \(item.description)", bundle: .module, locale: locale)
                    case .due: String(localized: "upcoming.day.due \(item.description)", bundle: .module, locale: locale)
                    case .late: String(localized: "upcoming.day.late \(item.description)", bundle: .module, locale: locale)
                    }
                }
            }
            out[day] = Text("upcoming.day \(date) \(list.formatted(.list(type: .and).locale(locale)))", bundle: #bundle)
        }
    }

    /// Paid is an accent ring, due and late are filled dots.
    func mark(_ status: Recurring.Status) -> DayMark {
        switch status {
        case .paid: DayMark(.accent, filled: false)
        case .due: DayMark(.accent)
        case .late: DayMark(.amber)
        }
    }
}

struct TaxesRow: View {
    @Environment(\.locale) private var locale

    var body: some View {
        DetailLink(value: UpcomingRoute.taxes) {
            HStack(spacing: 12) {
                Image(systemName: "building.columns")
                    .foregroundStyle(Color.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("upcoming.fopTaxes", bundle: #bundle).foregroundStyle(Color.ink)
                    if let next = FOPTaxes.nextDeadline() {
                        let date = next.date.formatted(.dateTime.day().month(.wide).locale(locale))
                        Group {
                            switch next.kind {
                            case .esv: Text("upcoming.fopTaxes.esv \(date)", bundle: #bundle)
                            case .declaration: Text("upcoming.fopTaxes.declaration \(date)", bundle: #bundle)
                            case .payment: Text("upcoming.fopTaxes.payment \(date)", bundle: #bundle)
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct UpcomingRow: View {
    let item: UpcomingOverview.Item
    let month: MonthKey
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the amount moves under the name, as in DayRow.
        let tall = typeSize.isAccessibilitySize
        HStack(alignment: tall ? .top : .center, spacing: 12) {
            Image(systemName: item.categoryKey.map(CategoryStyle.symbol) ?? "repeat")
                .foregroundStyle(item.categoryKey.map(CategoryStyle.ink) ?? .accent)
                .frame(minWidth: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // A long single word shrinks instead of breaking mid-word.
                Group { if tall { WholeWords(item.description) } else { Text(item.description) } }
                    .foregroundStyle(Color.ink)
                RecurringStatusLine(item: item, month: month).font(.footnote)
                if tall { amountText }
            }
            if !tall {
                Spacer(minLength: 8)
                amountText
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    var amountText: some View {
        Text(Money(minor: item.ownMinor, currency: item.currency).formatted(locale: locale))
            .monospacedDigit()
            .fontDesign(.rounded)
            .foregroundStyle(item.status == .paid ? Color.textSecondary : Color.ink)
            .strikethrough(item.status == .paid)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
    }

}

#Preview("Upcoming") {
    NavigationStack { UpcomingView(model: UpcomingModel(store: try! .sample())) }
}

#Preview("Upcoming, uk, largest text") {
    NavigationStack { UpcomingView(model: UpcomingModel(store: try! .sample())) }
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}
