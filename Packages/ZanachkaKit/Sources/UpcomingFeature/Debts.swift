import DesignSystem
import Domain
import Store
import SwiftUI
import UserNotifications

/// A recurring payment or a dated debt on Upcoming's timeline.
public enum TimelineEntry: Sendable, Equatable, Identifiable {
    case payment(UpcomingOverview.Item)
    case debt(DebtsOverview.Item, day: Int)

    public var id: String {
        switch self {
        case .payment(let p): p.id
        case .debt(let d, _): "debt|\(d.id)"
        }
    }

    var day: Int {
        switch self {
        case .payment(let p): p.day
        case .debt(_, let day): day
        }
    }

    /// An overdue debt reads as late, an open one as due.
    var status: Recurring.Status {
        switch self {
        case .payment(let p): p.status
        case .debt(let d, _): d.isOverdue ? .late : .due
        }
    }

    /// Payments in their order, then open debts due this month, by day.
    static func merge(_ payments: [UpcomingOverview.Item], debts: DebtsOverview?, month: MonthKey, calendar: Calendar) -> [TimelineEntry] {
        let dated = (debts?.open ?? []).compactMap { d -> TimelineEntry? in
            guard let due = d.dueDate, MonthKey(due, calendar: calendar) == month else { return nil }
            return .debt(d, day: calendar.component(.day, from: due))
        }
        return (payments.map(TimelineEntry.payment) + dated).enumerated()
            .sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }
            .map(\.element)
    }
}

/// One generic local notification per due day: it names no person and no amount.
@MainActor
enum DebtReminders {
    static let prefix = "debt-due-"
    static let hour = 10

    /// Asked once, when the first due date is set.
    static func requestPermission() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    static func reschedule(_ debts: [DebtsOverview.Item], today: Date, calendar: Calendar) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard [.authorized, .provisional].contains(await center.notificationSettings().authorizationStatus) else { return }
        let start = calendar.startOfDay(for: today)
        let days = Set(debts.compactMap { d in d.dueDate.flatMap { $0 >= start ? d.dueDay : nil } })
        for day in days.sorted() {
            guard let date = DueDay.date(day, calendar: calendar) else { continue }
            var parts = calendar.dateComponents([.year, .month, .day], from: date)
            parts.hour = hour
            let content = UNMutableNotificationContent()
            content.body = String(localized: "debt.notification", bundle: .module)
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + day, content: content, trigger: trigger))
        }
    }
}

let debtCurrencies = ["UAH", "USD", "EUR", "PLN", "GBP"]

/// "Debts" in Upcoming: the net line, "I owe", "Owed to me" and the paid ones behind a link.
struct DebtsSections: View {
    let model: UpcomingModel
    @State private var adding = false
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let debts = model.debts
        WalletSection {
            if let debts, !debts.open.isEmpty {
                LabeledContent {
                    Text(Money.uah(abs(debts.netMinor)).formatted(locale: locale))
                        .monospacedDigit()
                        .fontDesign(.rounded)
                        .foregroundStyle(debts.netMinor > 0 ? Color.accent : Color.ink)
                        .contentTransition(.numericText(value: Double(debts.netMinor)))
                        .animation(Motion.value.unless(reduceMotion), value: debts.netMinor)
                } label: {
                    Text(debts.netMinor < 0 ? "debts.net.youOwe" : "debts.net.owedToYou", bundle: #bundle).foregroundStyle(Color.ink)
                    if debts.open.contains(where: { $0.currency != "UAH" }) { Text("debts.net.rate", bundle: #bundle) }
                    if debts.hasUncounted { Text("debts.net.uncounted", bundle: #bundle) }
                }
            }
            Button { adding = true } label: {
                Label { Text("debts.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
            }
            .tint(Color.accent)
            .sheet(isPresented: $adding) { DebtEditor(model: model, editing: nil) }
        } header: {
            Text("debts.title", bundle: #bundle)
        }
        if let debts {
            // Dated debts shown on the timeline above are not repeated here.
            let shown = Set((model.timeline + model.next).compactMap { if case .debt(let d, _) = $0 { d.id } else { nil } })
            let iOwe = debts.iOwe.filter { !shown.contains($0.id) }
            let owedToMe = debts.owedToMe.filter { !shown.contains($0.id) }
            if !iOwe.isEmpty {
                WalletSection {
                    ForEach(iOwe) { DebtLink(model: model, item: $0) }
                } header: {
                    Text("debts.iOwe", bundle: #bundle)
                }
            }
            if !owedToMe.isEmpty {
                WalletSection {
                    ForEach(owedToMe) { DebtLink(model: model, item: $0) }
                } header: {
                    Text("debts.owedToMe", bundle: #bundle)
                }
            }
            if !debts.paid.isEmpty {
                Section {
                    NavigationLink(value: UpcomingRoute.paidDebts) {
                        LabeledContent {
                            Text(debts.paid.count, format: .number)
                        } label: {
                            Text("debts.paid.title", bundle: #bundle)
                        }
                    }
                }
            }
        }
    }
}

struct DebtLink: View {
    let model: UpcomingModel
    let item: DebtsOverview.Item
    var inTimeline = false

    var body: some View {
        NavigationLink(value: UpcomingRoute.debt(item.id)) { DebtRow(item: item, inTimeline: inTimeline) }
    }
}

struct DebtRow: View {
    let item: DebtsOverview.Item
    /// Among the bills, the name reads "Debt · Ostap".
    var inTimeline = false
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the amounts move under the name, as in DayRow.
        let tall = typeSize.isAccessibilitySize
        HStack(alignment: tall ? .top : .center, spacing: 12) {
            Image(systemName: item.direction == .iOwe ? "arrow.up.forward.circle" : "arrow.down.backward.circle")
                .foregroundStyle(Color.accent)
                .frame(minWidth: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if tall {
                        WholeWords(inTimeline ? String(localized: "upcoming.debt \(item.name)", bundle: .module) : item.name)
                    } else if inTimeline {
                        Text("upcoming.debt \(item.name)", bundle: #bundle)
                    } else {
                        Text(verbatim: item.name)
                    }
                }
                .foregroundStyle(Color.ink)
                DueLine(item: item).font(.footnote)
                if tall { amounts(.leading) }
            }
            if !tall {
                Spacer(minLength: 8)
                amounts(.trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    func amounts(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(Money(minor: item.isPaid ? item.amountMinor : item.remainingMinor, currency: item.currency).formatted(locale: locale))
                .monospacedDigit()
                .fontDesign(.rounded)
                .foregroundStyle(item.isPaid ? Color.textSecondary : Color.ink)
                .strikethrough(item.isPaid)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
            if !item.isPaid, item.repaidMinor > 0 {
                Text("debts.of \(Money(minor: item.amountMinor, currency: item.currency).formatted(locale: locale))", bundle: #bundle)
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
            }
        }
    }
}

/// "Due 12 December", amber once overdue.
struct DueLine: View {
    let item: DebtsOverview.Item
    @Environment(\.locale) private var locale

    var body: some View {
        if item.isPaid {
            Text("debts.status.paid", bundle: #bundle).foregroundStyle(Color.textSecondary)
        } else if let due = item.dueDate {
            let date = due.formatted(.dateTime.day().month(.wide).locale(locale))
            if item.isOverdue {
                Text("debts.overdue \(date)", bundle: #bundle).foregroundStyle(Color.amber)
            } else {
                Text("debts.due \(date)", bundle: #bundle).foregroundStyle(Color.textSecondary)
            }
        } else {
            Text("debts.noDue", bundle: #bundle).foregroundStyle(Color.textSecondary)
        }
    }
}

struct DebtDetailView: View {
    let model: UpcomingModel
    let id: String
    @State private var editing = false
    @State private var repaying = false
    @State private var removing: DebtsOverview.Repayment?
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager

    var item: DebtsOverview.Item? {
        guard let d = model.debts else { return nil }
        return (d.open + d.paid).first { $0.id == id }
    }

    var body: some View {
        WalletList {
            if let item {
                Section {
                    VStack(spacing: 4) {
                        Text(item.direction == .iOwe ? "debts.iOwe" : "debts.owedToMe", bundle: #bundle)
                            .font(.subheadline)
                            .foregroundStyle(Color.ink.opacity(0.85))
                        Text(Money(minor: item.remainingMinor, currency: item.currency).formatted(locale: locale))
                            .font(.amount())
                            .monospacedDigit()
                            .fontDesign(.rounded)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .foregroundStyle(Color.ink)
                            .contentTransition(.numericText(value: Double(item.remainingMinor)))
                            .animation(Motion.value.unless(reduceMotion), value: item.remainingMinor)
                        if item.repaidMinor > 0 {
                            Text("debts.of \(Money(minor: item.amountMinor, currency: item.currency).formatted(locale: locale))", bundle: #bundle)
                                .font(.footnote)
                                .foregroundStyle(Color.textSecondary)
                        }
                        DueLine(item: item).font(.footnote)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                }
                WalletSection {
                    if !item.isPaid {
                        Button { repaying = true } label: {
                            Label { Text("debts.addRepayment", bundle: #bundle) } icon: { Image(systemName: "plus.circle") }
                        }
                        Button { markPaid(item.id) } label: {
                            Label { Text("debts.markPaid", bundle: #bundle) } icon: { Image(systemName: "checkmark.circle") }
                        }
                    } else if item.markedPaid {
                        Button { Task { await model.setPaid(item.id, false) } } label: {
                            Label { Text("debts.reopen", bundle: #bundle) } icon: { Image(systemName: "arrow.uturn.backward") }
                        }
                    }
                } footer: {
                    if model.saveFailed { Text("debts.saveFailed", bundle: #bundle).foregroundStyle(Color.amber) }
                }
                .tint(Color.accent)
                WalletSection {
                    if item.repayments.isEmpty {
                        Text("debts.history.empty", bundle: #bundle).foregroundStyle(Color.textSecondary)
                    }
                    ForEach(item.repayments) { r in
                        HStack {
                            Text(r.paidAt, format: .dateTime.day().month(.wide).year())
                            if r.fromBank {
                                Image(systemName: "building.columns")
                                    .foregroundStyle(Color.textSecondary)
                                    .accessibilityLabel(Text("debts.fromBank", bundle: #bundle))
                            }
                            Spacer(minLength: 8)
                            Text(Money(minor: r.amountMinor, currency: item.currency).formatted(locale: locale)).monospacedDigit()
                        }
                        .foregroundStyle(Color.ink)
                        .accessibilityElement(children: .combine)
                        .swipeActions {
                            // No destructive role here: the row stays while the confirmation asks.
                            Button { removing = r } label: {
                                Label { Text("debts.repayment.remove", bundle: #bundle) } icon: { Image(systemName: "trash") }
                            }
                            .tint(.red)
                        }
                    }
                } header: {
                    Text("debts.history", bundle: #bundle)
                }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(item.map { Text(verbatim: $0.name) } ?? Text(verbatim: ""))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = true } label: { Text("debts.edit", bundle: #bundle) }
                    .disabled(item == nil)
            }
        }
        .sheet(isPresented: $editing) { if let item { DebtEditor(model: model, editing: item) } }
        .sheet(isPresented: $repaying) { if let item { RepaymentSheet(model: model, item: item) } }
        .confirmationDialog(
            Text("debts.repayment.remove.confirm", bundle: #bundle),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing
        ) { r in
            Button(role: .destructive) { Task { await model.deleteRepayment(r.id) } } label: {
                Text("debts.repayment.remove", bundle: #bundle)
            }
        }
        .onChange(of: item == nil) { _, gone in if gone { dismiss() } }
    }

    /// Shake to undo reopens it; "Reopen" also shows in place of the button.
    func markPaid(_ id: String) {
        let model = model
        Task {
            guard await model.setPaid(id, true) else { return }
            undoManager?.registerUndo(withTarget: model) { model in Task { await model.setPaid(id, false) } }
            undoManager?.setActionName(String(localized: "debts.markPaid", bundle: .module))
        }
    }
}

struct PaidDebtsView: View {
    let model: UpcomingModel

    var body: some View {
        WalletList {
            ForEach(model.debts?.paid ?? []) { DebtLink(model: model, item: $0) }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text("debts.paid.title", bundle: #bundle))
    }
}

/// Add or edit a debt: who, how much, and an optional due date.
struct DebtEditor: View {
    let model: UpcomingModel
    let editing: DebtsOverview.Item?
    @State private var direction = DebtDirection.iOwe
    @State private var name = ""
    @State private var amount = ""
    @State private var currency = "UAH"
    @State private var hasDue = false
    @State private var due = Date()
    @State private var failed = false
    @State private var confirmsDelete = false
    @State private var initial: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $direction) {
                        Text("debts.iOwe", bundle: #bundle).tag(DebtDirection.iOwe)
                        Text("debts.owedToMe", bundle: #bundle).tag(DebtDirection.owedToMe)
                    } label: {
                        Text("debts.direction", bundle: #bundle)
                    }
                    // The segmented control stays tiny at accessibility sizes; inline rows grow with the text.
                    .pickerStyle(segmentedOrInlineAt: typeSize)
                    TextField(text: $name) { Text("debts.name", bundle: #bundle) }
                    TextField(text: $amount) { Text("debts.amount", bundle: #bundle) }
                        .font(.amount(.title2))
                        #if os(iOS)
                            .keyboardType(.decimalPad)
                        #endif
                    // Repayments are kept in the debt's currency, so it stays once there are any.
                    Picker(selection: $currency) {
                        ForEach(currencies, id: \.self) { Text(verbatim: Money.pickerName($0, locale: locale)) }
                    } label: {
                        Text("debts.currency", bundle: #bundle)
                    }
                    .pickerStyle(navigationLinkAt: typeSize)
                    .disabled(editing?.repayments.isEmpty == false)
                }
                WalletSection {
                    Toggle(isOn: $hasDue) { Text("debts.hasDue", bundle: #bundle) }
                    if hasDue {
                        DatePicker(selection: $due, displayedComponents: .date) { Text("debts.dueDate", bundle: #bundle) }
                    }
                } footer: {
                    if hasDue { Text("debts.reminder.note", bundle: #bundle) }
                }
                if editing != nil {
                    Section {
                        Button(role: .destructive) { confirmsDelete = true } label: { Text("debts.delete", bundle: #bundle) }
                    }
                }
                if failed {
                    Text("debts.saveFailed", bundle: #bundle).foregroundStyle(Color.amber)
                }
            }
            .navigationTitle(Text(editing == nil ? "debts.new" : "debts.editTitle", bundle: #bundle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardButton(isDirty: isDirty) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save() }
                        .disabled(minor == nil || trimmed.isEmpty)
                }
            }
            .confirmationDialog(Text("debts.delete", bundle: #bundle), isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button(role: .destructive) {
                    guard let editing else { return }
                    Task { if await model.deleteDebt(editing.id) { dismiss() } else { failed = true } }
                } label: {
                    Text("debts.delete", bundle: #bundle)
                }
            } message: {
                Text("debts.delete.confirm", bundle: #bundle)
            }
            .task {
                guard initial == nil else { return }
                if let editing {
                    direction = editing.direction
                    name = editing.name
                    currency = editing.currency
                    amount = Money(minor: editing.amountMinor, currency: editing.currency).decimal
                        .formatted(.number.precision(.fractionLength(0...Money.fractionDigits(editing.currency))).grouping(.never).locale(locale))
                    if let date = editing.dueDate {
                        hasDue = true
                        due = date
                    }
                }
                initial = snapshot
            }
        }
        .interactiveDismissDisabled(isDirty)
    }

    var snapshot: String { ["\(direction)", name, amount, currency, "\(hasDue)", "\(due.timeIntervalSince1970)"].joined(separator: "|") }

    var isDirty: Bool { initial.map { $0 != snapshot } ?? false }

    var currencies: [String] { debtCurrencies.contains(currency) ? debtCurrencies : debtCurrencies + [currency] }

    var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var minor: Int? {
        Money.parse(amount, currency: currency, locale: locale).flatMap { $0 > 0 ? $0 : nil }
    }

    func save() {
        guard let minor else { return }
        let dueDay = hasDue ? DueDay.string(due, calendar: calendar) : nil
        let (direction, name, currency) = (direction, trimmed, currency)
        Task {
            let saved = if let editing {
                await model.updateDebt(editing.id, direction: direction, name: name, amountMinor: minor, currency: currency, dueDay: dueDay)
            } else {
                await model.addDebt(direction, name: name, amountMinor: minor, currency: currency, dueDay: dueDay)
            }
            if saved { dismiss() } else { failed = true }
        }
    }
}

/// Part of a debt paid back outside the bank, e.g. in cash.
struct RepaymentSheet: View {
    let model: UpcomingModel
    let item: DebtsOverview.Item
    @State private var amount = ""
    @State private var date = Date()
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            Form {
                WalletSection {
                    TextField(text: $amount) { Text("debts.repayment.amount \(item.currency)", bundle: #bundle) }
                        .font(.amount(.title2))
                        #if os(iOS)
                            .keyboardType(.decimalPad)
                        #endif
                    DatePicker(selection: $date, in: ...Date(), displayedComponents: .date) { Text("debts.repayment.date", bundle: #bundle) }
                } footer: {
                    if failed { Text("debts.saveFailed", bundle: #bundle).foregroundStyle(Color.amber) }
                }
            }
            .navigationTitle(Text("debts.repayment.title", bundle: #bundle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        guard let minor else { return }
                        Task { if await model.addRepayment(to: item.id, amountMinor: minor, at: date) { dismiss() } else { failed = true } }
                    }
                    .disabled(minor == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    var minor: Int? {
        Money.parse(amount, currency: item.currency, locale: locale).flatMap { $0 > 0 ? $0 : nil }
    }
}

extension View {
    @ViewBuilder func pickerStyle(segmentedOrInlineAt typeSize: DynamicTypeSize) -> some View {
        if typeSize.isAccessibilitySize {
            pickerStyle(.inline)
        } else {
            pickerStyle(.segmented)
        }
    }
}
