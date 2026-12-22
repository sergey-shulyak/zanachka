import DesignSystem
import Domain
import Store
import SwiftUI

/// A payment that opens its receipt; swipe, context menu and VoiceOver offer the same actions.
/// The list it sits in presents them with `paymentActions`.
public struct PaymentRow: View {
    let row: MonthOverview.Row
    let model: MonthModel
    @Binding var action: RowAction?
    var showsDay = false

    public init(row: MonthOverview.Row, model: MonthModel, action: Binding<RowAction?>, showsDay: Bool = false) {
        self.row = row
        self.model = model
        _action = action
        self.showsDay = showsDay
    }

    public var body: some View {
        Button { action = .receipt(row) } label: { DayRow(row: row, showsDay: showsDay).contentShape(.rect) }
            .buttonStyle(.plain)
            .selectedInDetail(ShownReceipt(id: row.id))
            .accessibilityHint(Text("receipt.hint", bundle: #bundle))
            // Anchored here so the popover points at the row whose action asked.
            .confirmationDialog(
                Text("month.delete.confirm", bundle: #bundle), isPresented: confirmingDelete, titleVisibility: .visible
            ) {
                Button(role: .destructive) { Task { await model.deleteManualEntry(row.id) } } label: {
                    Text("month.delete.action", bundle: #bundle)
                }
            }
            // A full swipe would take a withdrawal or repayment off at once and change balances.
            .swipeActions(allowsFullSwipe: row.debtID == nil && row.holdingID == nil && row.investmentID == nil && row.loanDebtID == nil) { RowActions(row: row, model: model, swipe: true) { action = $0 } }
            .contextMenu { RowActions(row: row, model: model) { action = $0 } }
            .accessibilityActions { RowActions(row: row, model: model) { action = $0 } }
    }

    var confirmingDelete: Binding<Bool> {
        Binding(
            get: { if case .delete(let r) = action { r.id == row.id } else { false } },
            set: { if !$0, case .delete(let r) = action, r.id == row.id { action = nil } })
    }
}

extension View {
    /// Presents what a payment row asked for: its sheet, or the confirmation before a typed entry is deleted.
    public func paymentActions(_ action: Binding<RowAction?>, model: MonthModel) -> some View {
        modifier(PaymentActions(action: action, model: model))
    }
}

struct PaymentActions: ViewModifier {
    @Binding var action: RowAction?
    let model: MonthModel
    @State private var picked = 0
    @Environment(\.showReceipt) private var showReceipt

    func body(content: Content) -> some View {
        content
            .sheet(item: sheet) { shown in
                RowActionSheet(action: shown, model: model, next: { action = $0 }, picked: { picked += 1 })
            }
            .onChange(of: action?.id) {
                if let showReceipt, case .receipt(let row) = action {
                    action = nil
                    showReceipt.open(row)
                }
            }
            .sensoryFeedback(.selection, trigger: picked)
    }

    var deleting: MonthOverview.Row? {
        if case .delete(let row) = action { row } else { nil }
    }

    var sheet: Binding<RowAction?> {
        Binding(
            get: {
                if deleting != nil { return nil }
                if showReceipt != nil, case .receipt = action { return nil }
                return action
            }, set: { action = $0 })
    }
}

/// A row whose receipt regular width shows beside the list.
public struct ShownReceipt: Hashable {
    let id: String

    public init(id: String) {
        self.id = id
    }
}

/// Where a receipt opens instead of a sheet: regular width shows it beside the list.
public struct ShowReceipt {
    let open: @MainActor (MonthOverview.Row) -> Void

    public init(_ open: @escaping @MainActor (MonthOverview.Row) -> Void) {
        self.open = open
    }
}

extension EnvironmentValues {
    @Entry public var showReceipt: ShowReceipt?
}

/// A receipt shown in an inspector or a detail column; `close` replaces the sheet's dismiss.
public struct ReceiptPage: View {
    let row: MonthOverview.Row
    let model: MonthModel
    let close: () -> Void

    public init(row: MonthOverview.Row, model: MonthModel, close: @escaping () -> Void) {
        self.row = row
        self.model = model
        self.close = close
    }

    public var body: some View {
        ReceiptView(row: row, model: model, act: { _ in }, close: close)
    }
}

/// The sheet a row action opens.
struct RowActionSheet: View {
    let action: RowAction
    let model: MonthModel
    let next: (RowAction?) -> Void
    let picked: () -> Void
    /// Set when pushed inside the receipt, which it then closes.
    var done: (() -> Void)?

    var body: some View {
        switch action {
        case .receipt(let row):
            ReceiptView(row: row, model: model, picked: picked, act: { next($0) })
        case .recategorize(let row):
            CategoryPicker(
                selected: row.categoryKey, create: { await model.addCategory($0) },
                choose: { key in
                    picked()
                    Task { await model.setCategory(key, for: row.id) }
                }, done: done)
        case .withdraw(let row):
            WithdrawalPicker(model: model, row: row, done: done)
        case .invest(let row):
            InvestmentPicker(model: model, row: row, done: done)
        case .repay(let row):
            RepaymentPicker(model: model, row: row, done: done)
        case .lend(let row):
            LoanEditor(model: model, row: row, done: done)
        case .edit(let row):
            ManualEntrySheet(model: model, editing: row, done: done)
        case .delete:
            // Asked by a confirmation, never in a sheet.
            EmptyView()
        }
    }
}

struct PaymentsRoute: Hashable {}

/// Every payment of the shown month by day, newest first; Overview shows only the latest.
struct PaymentsView: View {
    let model: MonthModel
    @State private var action: RowAction?

    var body: some View {
        WalletList {
            if let days = model.overview?.days, !days.isEmpty {
                DaySections(days: days, model: model, action: $action)
            } else {
                Section { EngravedNote { Text(model.hasBank == false ? "month.empty.manual" : "month.empty", bundle: #bundle) } }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text("month.payments.all", bundle: #bundle))
        .navigationSubtitle(Text(model.month.date, format: .dateTime.month(.wide).year()))
        .paymentActions($action, model: model)
    }
}

/// Payments grouped under their day.
struct DaySections: View {
    let days: [MonthOverview.Day]
    let model: MonthModel
    @Binding var action: RowAction?

    var body: some View {
        ForEach(days) { day in
            WalletSection {
                ForEach(day.rows) { PaymentRow(row: $0, model: model, action: $action) }
            } header: {
                Text(day.date, format: .dateTime.weekday(.wide).day().month(.wide))
            }
        }
    }
}

#Preview("All payments") {
    let model = MonthModel(store: try! .sample())
    NavigationStack {
        PaymentsView(model: model).task { await model.reload() }
    }
}
