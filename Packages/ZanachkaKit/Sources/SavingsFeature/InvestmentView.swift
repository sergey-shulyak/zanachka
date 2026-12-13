import DesignSystem
import Domain
import Store
import SwiftUI

/// Navigation value for an investment; holdings push a plain id.
struct InvestmentLink: Hashable {
    let id: String
}

extension InvestmentKind {
    var title: Text {
        switch self {
        case .deposit: Text("investment.kind.deposit", bundle: #bundle)
        case .bonds: Text("investment.kind.bonds", bundle: #bundle)
        case .stocks: Text("investment.kind.stocks", bundle: #bundle)
        case .other: Text("investment.kind.other", bundle: #bundle)
        }
    }

    var symbol: String {
        switch self {
        case .deposit: "building.columns"
        case .bonds: "scroll"
        case .stocks: "chart.line.uptrend.xyaxis"
        case .other: "square.stack.3d.up"
        }
    }
}

/// One investment: current value, value history and a way to type a new value. No gain is shown.
struct InvestmentView: View {
    let model: SavingsModel
    let id: String
    @State private var detail: InvestmentDetail?
    @State private var usage: Store.InvestmentUsage?
    @State private var recording = false
    @State private var savedCount = 0
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WalletList {
            if let d = detail {
                let kind = InvestmentKind(rawValue: d.investment.kind) ?? .other
                WalletSection {
                    VStack(spacing: 4) {
                        Text(Money(minor: d.valueMinor, currency: d.investment.currency).formatted(locale: locale))
                            .font(.amount())
                            .monospacedDigit()
                            .fontDesign(.rounded)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .foregroundStyle(Color.ink)
                            .contentTransition(.numericText(value: Double(d.valueMinor)))
                            .animation(Motion.value.unless(reduceMotion), value: d.valueMinor)
                        kind.title
                            .font(.subheadline)
                            .foregroundStyle(Color.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                    Button { recording = true } label: {
                        Label { Text("investment.record", bundle: #bundle) } icon: { Image(systemName: "pencil") }
                    }
                } footer: {
                    Text("investment.carried", bundle: #bundle)
                }
                if !d.payments.isEmpty {
                    WalletSection {
                        ForEach(d.payments) { PaymentRow(payment: $0, currency: d.investment.currency) }
                    } header: {
                        Text("investment.payments", bundle: #bundle)
                    } footer: {
                        if d.payments.contains(where: { !$0.counts }) { Text("investment.payments.note", bundle: #bundle) }
                    }
                }
                WalletSection {
                    if d.history.count > 1 {
                        HistoryChart(history: d.history, currency: d.investment.currency)
                    }
                    ForEach(d.history) { v in
                        LabeledContent {
                            Text(Money(minor: v.minor, currency: d.investment.currency).formatted(locale: locale))
                                .monospacedDigit()
                                .fontDesign(.rounded)
                        } label: {
                            Text(v.recordedAt, format: .dateTime.day().month(.wide).year())
                        }
                    }
                } header: {
                    Text("investment.history", bundle: #bundle)
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(detail?.investment.name ?? "")
        .task {
            detail = await model.investmentDetail(id)
            usage = await model.investmentUsage(id)
        }
        .modifier(
            RenameDelete(
                name: detail?.investment.name, placeholder: Text("investment.name", bundle: #bundle),
                message: deleteMessage,
                rename: { name in
                    let saved = await model.renameInvestment(id, to: name)
                    detail = await model.investmentDetail(id)
                    return saved
                },
                delete: { await model.deleteInvestment(id) }))
        .sheet(isPresented: $recording) {
            if let d = detail {
                AmountSheet(title: Text("investment.record", bundle: #bundle), currency: d.investment.currency) { minor in
                    let saved = await model.recordInvestmentValue(of: id, amountMinor: minor)
                    if saved { savedCount += 1 }
                    detail = await model.investmentDetail(id)
                    return saved
                }
            }
        }
        .sensoryFeedback(.success, trigger: savedCount)
    }
}

/// A bank payment put into the investment; grey once a typed value has replaced it.
private struct PaymentRow: View {
    let payment: InvestmentDetail.Payment
    let currency: String
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let paid = Money(minor: payment.paidMinor, currency: payment.paidCurrency).formatted(locale: locale)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(payment.description).foregroundStyle(payment.counts ? Color.ink : Color.textSecondary)
                Group {
                    Text(payment.occurredAt, format: .dateTime.day().month(.wide).year())
                    if payment.paidCurrency != currency, payment.minor != nil { Text(verbatim: paid) }
                    if !payment.counts { Text("investment.payments.included", bundle: #bundle) }
                }
                .font(.caption)
                .foregroundStyle(Color.textSecondary)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            // Without a rate only what was paid is known, and it isn't in the value yet.
            Text(verbatim: payment.minor.map { "+" + Money(minor: $0, currency: currency).formatted(locale: locale) } ?? paid)
                .monospacedDigit()
                .fontDesign(.rounded)
                .foregroundStyle(payment.counts && payment.minor != nil ? Color.ink : Color.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct AddInvestmentSheet: View {
    let model: SavingsModel
    @State private var name = ""
    @State private var kind = InvestmentKind.deposit
    @State private var currency = "UAH"
    @State private var amount = ""
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            Form {
                TextField(text: $name) { Text("investment.name", bundle: #bundle) }
                Picker(selection: $kind) {
                    ForEach(InvestmentKind.allCases, id: \.self) { $0.title }
                } label: {
                    Text("investment.kind", bundle: #bundle)
                }
                Picker(selection: $currency) {
                    ForEach(investmentCurrencies, id: \.self) { Text(verbatim: Money.pickerName($0, locale: locale)) }
                } label: {
                    Text("holding.currency", bundle: #bundle)
                }
                .pickerStyle(navigationLinkAt: typeSize)
                AmountRow(Text("investment.value", bundle: #bundle), text: $amount, currency: currency)
                if failed { Text("save.failed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
            .navigationTitle(Text("savings.investment.add", bundle: #bundle))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardButton(isDirty: isDirty) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        let minor = Money.parse(amount, currency: currency, locale: locale) ?? 0
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        Task {
                            if await model.addInvestment(name: trimmed, kind: kind, currency: currency, amountMinor: minor) {
                                dismiss()
                            } else {
                                failed = true
                            }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || Money.isInvalid(amount, currency: currency, locale: locale))
                }
            }
        }
        .interactiveDismissDisabled(isDirty)
    }

    var isDirty: Bool { !name.isEmpty || !amount.isEmpty || kind != .deposit || currency != "UAH" }
}

extension InvestmentView {
    var deleteMessage: String {
        var lines = [String(localized: "investment.delete.history", bundle: .module)]
        if let usage, usage.payments > 0 { lines.append(String(localized: "investment.delete.payments \(usage.payments)", bundle: .module)) }
        return lines.joined(separator: "\n")
    }
}
