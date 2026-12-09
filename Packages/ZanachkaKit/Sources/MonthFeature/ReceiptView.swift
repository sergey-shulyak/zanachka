import DesignSystem
import Domain
import Store
import SwiftUI

/// What the user can do with a row: the swipe actions, repeated in the context menu, VoiceOver actions and the receipt.
public enum RowAction: Identifiable {
    case receipt(MonthOverview.Row)
    case recategorize(MonthOverview.Row)
    case withdraw(MonthOverview.Row)
    case repay(MonthOverview.Row)
    /// "Lent money" or "Borrowed money", by the row's sign.
    case lend(MonthOverview.Row)
    case edit(MonthOverview.Row)
    /// A typed entry; asks first.
    case delete(MonthOverview.Row)

    public var id: String {
        switch self {
        case .receipt(let r): "receipt-\(r.id)"
        case .recategorize(let r): "category-\(r.id)"
        case .withdraw(let r): "withdraw-\(r.id)"
        case .repay(let r): "repay-\(r.id)"
        case .lend(let r): "lend-\(r.id)"
        case .edit(let r): "edit-\(r.id)"
        case .delete(let r): "delete-\(r.id)"
        }
    }
}

/// The row's actions as buttons; the same list serves swipe, context menu and VoiceOver.
struct RowActions: View {
    let row: MonthOverview.Row
    let model: MonthModel
    /// In a swipe the delete button carries no destructive role, so the row stays while the confirmation asks.
    var swipe = false
    let act: (RowAction) -> Void
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        if row.isManual {
            Button(role: swipe ? nil : .destructive) { act(.delete(row)) } label: {
                Label { Text("month.delete", bundle: #bundle) } icon: { Image(systemName: "trash") }
            }
            .tint(swipe ? Color.red : nil)
            Button { act(.edit(row)) } label: {
                Label { Text("month.edit", bundle: #bundle) } icon: { Image(systemName: "pencil") }
            }
            .swipeTint(Color.accent, swipe)
        } else if row.debtID != nil {
            Button { unmark() } label: {
                Label { Text("month.notRepayment", bundle: #bundle) } icon: { Image(systemName: "arrow.uturn.backward") }
            }
            .swipeTint(Color.ink, swipe)
        } else if row.loanDebtID != nil {
            Button { unmark() } label: {
                Label { Text("month.notLoan", bundle: #bundle) } icon: { Image(systemName: "arrow.uturn.backward") }
            }
            .swipeTint(Color.ink, swipe)
        } else if row.holdingID != nil {
            Button { unmark() } label: {
                Label { Text("month.notWithdrawal", bundle: #bundle) } icon: { Image(systemName: "arrow.uturn.backward") }
            }
            .swipeTint(Color.ink, swipe)
        } else {
            Button { act(.recategorize(row)) } label: {
                Label { Text("month.recategorize", bundle: #bundle) } icon: { Image(systemName: "tag") }
            }
            .swipeTint(Color.accent, swipe)
            if row.amountMinor < 0 {
                Button { act(.withdraw(row)) } label: {
                    Label { Text("month.withdrawal", bundle: #bundle) } icon: { Image(systemName: "banknote") }
                }
                .swipeTint(Color.ink, swipe)
            }
            if row.kind == .expense || row.kind == .income {
                Button { act(.repay(row)) } label: {
                    Label { Text("month.repayment", bundle: #bundle) } icon: { Image(systemName: "person.2") }
                }
                .swipeTint(Color.accent.opacity(0.75), swipe)
                // Swipe holds three buttons already; lending lives in the menu, the receipt and VoiceOver.
                if !swipe {
                    Button { act(.lend(row)) } label: {
                        Label {
                            Text(row.amountMinor < 0 ? "month.lent" : "month.borrowed", bundle: #bundle)
                        } icon: {
                            Image(systemName: "arrow.left.arrow.right")
                        }
                    }
                }
            }
        }
    }

    /// Changes balances, so shake to undo puts the mark back.
    func unmark() {
        let (model, row, undoManager) = (model, row, undoManager)
        let name = String(localized: row.loanDebtID != nil ? "month.notLoan" : row.debtID != nil ? "month.notRepayment" : "month.notWithdrawal", bundle: .module)
        Task {
            guard let restore = await model.unmark(row) else { return }
            undoManager?.registerUndo(withTarget: model) { _ in Task { await restore() } }
            undoManager?.setActionName(name)
        }
    }
}

/// A row's detail as a torn paper receipt; actions sit below it as native buttons.
struct ReceiptView: View {
    let row: MonthOverview.Row
    let model: MonthModel
    var picked: () -> Void = {}
    let act: (RowAction) -> Void
    /// Pickers and the editor open inside the receipt rather than as a second sheet.
    @State private var pushed: RowAction?
    @State private var ruleSaved = false
    /// The rule just saved; Undo shows for a few seconds while it is set.
    @State private var undoable: RuleChange?
    @State private var confirmingDelete = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    paper
                    VStack(spacing: 12) {
                        RowActions(row: row, model: model) { action in
                            switch action {
                            case .delete: confirmingDelete = true
                            case .recategorize, .withdraw, .repay, .lend, .edit: pushed = action
                            case .receipt:
                                dismiss()
                                act(action)
                            }
                        }
                        .buttonStyle(.bordered)
                        .confirmationDialog(Text("month.delete.confirm", bundle: #bundle), isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button(role: .destructive) {
                                Task {
                                    await model.deleteManualEntry(row.id)
                                    dismiss()
                                }
                            } label: {
                                Text("month.delete", bundle: #bundle)
                            }
                        }
                        if let rule = ruleCategory {
                            if ruleSaved {
                                Label {
                                    Text("receipt.always.done \(row.description) \(CategoryStyle.name(rule))", bundle: #bundle)
                                } icon: {
                                    Image(systemName: "checkmark.circle")
                                }
                                .font(.footnote)
                                .foregroundStyle(Color.accent)
                                if let change = undoable {
                                    Button {
                                        undoable = nil
                                        Task {
                                            await model.undo(change)
                                            ruleSaved = model.saveFailed
                                        }
                                    } label: {
                                        Text("review.undo", bundle: #bundle)
                                    }
                                    .buttonStyle(.bordered)
                                    .task {
                                        try? await Task.sleep(for: .seconds(6))
                                        withAnimation(Motion.value) { undoable = nil }
                                    }
                                }
                            } else {
                                Button {
                                    Task {
                                        undoable = await model.alwaysPut(row, in: rule)
                                        ruleSaved = undoable != nil
                                    }
                                } label: {
                                    Label {
                                        Text("receipt.always \(row.description) \(CategoryStyle.name(rule))", bundle: #bundle)
                                    } icon: {
                                        Image(systemName: "pin")
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    // One stack, one look: same width, style and tint; only Delete keeps its red.
                    .tint(Color.accent)
                    .controlSize(.large)
                    .buttonSizing(.flexible)
                    .multilineTextAlignment(.center)
                }
                .padding()
            }
            .background(.leather)
            .navigationTitle(Text("receipt.title", bundle: #bundle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            .navigationDestination(isPresented: Binding(get: { pushed != nil }, set: { if !$0 { pushed = nil } })) {
                if let pushed {
                    RowActionSheet(action: pushed, model: model, next: { _ in }, picked: picked, done: { dismiss() })
                }
            }
        }
        // Opens tall, so every action shows without dragging the sheet up.
        .presentationDetents([.large])
    }

    /// A rule only makes sense for a bank row the user can sort.
    var ruleCategory: String? {
        guard !row.isManual, row.holdingID == nil, row.debtID == nil, row.loanDebtID == nil, row.kind == .expense || row.kind == .income else { return nil }
        return row.categoryKey
    }

    var paper: some View {
        let dayRow = DayRow(row: row)
        return VStack(spacing: 16) {
            Image(systemName: dayRow.symbol)
                .font(.title)
                .foregroundStyle(Color.accent)
                .accessibilityHidden(true)
            Text(row.description)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(DayRow.amountText(row, locale: locale))
                .font(.amount(.title))
                .monospacedDigit()
                .fontDesign(.rounded)
                .foregroundStyle(row.amountMinor > 0 ? Color.accent : Color.ink)
            Divider().overlay(Color.ink.opacity(0.3))
            VStack(spacing: 10) {
                line(Text("receipt.date", bundle: #bundle)) {
                    Text(row.occurredAt, format: .dateTime.day().month(.wide).year().hour().minute())
                }
                if let source = row.source {
                    line(Text("receipt.source", bundle: #bundle)) { Text(verbatim: source) }
                }
                line(Text("receipt.category", bundle: #bundle)) { dayRow.subtitle }
            }
            .font(.subheadline)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 20)
        .padding(.vertical, 28)
        .frame(maxWidth: 420)
        .paperElevation(TornEdge())
        .accessibilityElement(children: .combine)
    }

    func line(_ title: Text, @ViewBuilder value: () -> some View) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                title.foregroundStyle(Color.textSecondary)
                Spacer(minLength: 12)
                value().multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                title.foregroundStyle(Color.textSecondary)
                value()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Paper torn along the top and bottom: small even teeth.
struct TornEdge: Shape {
    var tooth: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        let count = max(Int(rect.width / (tooth * 2)), 1)
        let step = rect.width / CGFloat(count)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + tooth / 2))
        for i in 0..<count {
            let x = rect.minX + CGFloat(i) * step
            p.addLine(to: CGPoint(x: x + step / 2, y: rect.minY))
            p.addLine(to: CGPoint(x: x + step, y: rect.minY + tooth / 2))
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tooth / 2))
        for i in (0..<count).reversed() {
            let x = rect.minX + CGFloat(i) * step
            p.addLine(to: CGPoint(x: x + step / 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: x, y: rect.maxY - tooth / 2))
        }
        p.closeSubpath()
        return p
    }
}

@MainActor private func sampleReceipt() -> some View {
    let store = try! Store.sample()
    let row = try! store.monthOverview(MonthKey(Date(), calendar: .current)).days.flatMap(\.rows).first { !$0.isManual && $0.categoryKey != nil }!
    return ReceiptView(row: row, model: MonthModel(store: store), act: { _ in })
}

#Preview("Receipt") {
    sampleReceipt()
}

#Preview("Receipt, uk, largest text") {
    sampleReceipt()
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}

extension View {
    /// Swipe actions tell themselves apart by colour; stacked on the receipt they share the accent instead.
    @ViewBuilder func swipeTint(_ color: Color, _ swipe: Bool) -> some View {
        if swipe { tint(color) } else { self }
    }
}
