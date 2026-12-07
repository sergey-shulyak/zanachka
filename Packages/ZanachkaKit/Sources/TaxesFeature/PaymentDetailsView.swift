import DesignSystem
import Domain
import Store
import SwiftUI
import UniformTypeIdentifiers

/// One tax for one quarter: what is left, the details to pay it by, and the payments counted.
struct PaymentDetailsView: View {
    let model: TaxesModel
    let quarter: String
    let type: Taxes.TaxType
    @State private var editingDetails = false
    @State private var addingPayment = false
    @State private var deleting: String?
    @Environment(\.locale) private var locale

    var body: some View {
        let d = model.data
        let line = d?.quarters.first { $0.quarter == quarter }?.taxes.first { $0.type == type }
        let left = max(0, -(line?.diff ?? 0))
        let recipient = d?.recipients[type]
        let payments = d?.payments.filter { $0.quarter == quarter && $0.type == type } ?? []
        WalletList {
            if let line {
                Section {
                    VStack(spacing: 4) {
                        Text(left > 0 ? "taxes.left" : "taxes.paidInFull", bundle: #bundle)
                            .font(.subheadline)
                            .foregroundStyle(Color.ink.opacity(0.85))
                        Text(Money.uah(left).formatted(locale: locale))
                            .font(.amount())
                            .monospacedDigit()
                            .fontDesign(.rounded)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .foregroundStyle(Color.ink)
                        Text("taxes.dueAndPaid \(money(line.due)) \(money(line.paid))", bundle: #bundle)
                            .font(.footnote)
                            .foregroundStyle(Color.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                }
            }
            if let r = recipient, !r.iban.isEmpty {
                WalletSection {
                    CopyRow(title: "taxes.details.recipient", value: r.name)
                    CopyRow(title: "taxes.details.iban", value: Taxes.normalizedIBAN(r.iban), shown: grouped(Taxes.normalizedIBAN(r.iban)))
                    CopyRow(title: "taxes.details.edrpou", value: r.edrpou)
                    CopyRow(title: "taxes.details.rnokpp", value: d?.rnokpp ?? "")
                    CopyRow(title: "taxes.details.purpose", value: Taxes.purpose(r.purpose, rnokpp: d?.rnokpp ?? "", quarter: quarter))
                    if left > 0 {
                        CopyRow(title: "taxes.details.amount", value: String(format: "%d.%02d", left / 100, left % 100), shown: money(left))
                    }
                } header: {
                    Text("taxes.details", bundle: #bundle)
                } footer: {
                    Text("taxes.details.footer", bundle: #bundle)
                }
            } else {
                WalletSection {
                    Button { editingDetails = true } label: {
                        Label { Text("taxes.details.add", bundle: #bundle) } icon: { Image(systemName: "building.columns") }
                    }
                } footer: {
                    Text("taxes.details.add.footer", bundle: #bundle)
                }
            }
            WalletSection {
                ForEach(payments) { p in
                    PaymentRow(payment: p)
                        .contextMenu {
                            if let txn = p.transactionID { moveMenu(txn, paidAt: p.paidAt) }
                        }
                        .swipeActions {
                            if p.transactionID == nil {
                                // No destructive role here: the row stays while the confirmation asks.
                                Button { deleting = p.id } label: {
                                    Label { Text("taxes.payment.delete", bundle: #bundle) } icon: { Image(systemName: "trash") }
                                }
                                .tint(.red)
                            }
                        }
                }
                Button { addingPayment = true } label: {
                    Label { Text("taxes.addPayment", bundle: #bundle) } icon: { Image(systemName: "plus.circle.fill") }
                }
            } header: {
                Text("taxes.payments", bundle: #bundle)
            } footer: {
                Text("taxes.payments.footer", bundle: #bundle)
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(Text("taxes.lineTitle \(FOPTaxes.quarterNumber(quarter)) \(String(quarter.prefix(4)))", bundle: #bundle))
        .toolbar {
            if let r = recipient, !r.iban.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { editingDetails = true } label: { Text("taxes.details.edit", bundle: #bundle) }
                }
            }
        }
        .sheet(isPresented: $editingDetails) {
            RecipientSheet(model: model, type: type, recipient: recipient, rnokpp: d?.rnokpp ?? "")
        }
        .sheet(isPresented: $addingPayment) { PaymentSheet(model: model, quarter: quarter, type: type) }
        .confirmationDialog(
            Text("taxes.payment.delete.confirm", bundle: #bundle),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting
        ) { id in
            Button(role: .destructive) { Task { await model.change { try $0.deleteTaxPayment(id) } } } label: {
                Text("taxes.payment.delete", bundle: #bundle)
            }
        }
    }

    /// A FOP card payment can count for the quarter before its date (the default) or its own, when paid ahead.
    @ViewBuilder func moveMenu(_ transactionID: String, paidAt: Date) -> some View {
        let day = FX.nbuDate(paidAt)
        ForEach([Taxes.quarterBefore(day), Taxes.quarterOf(day)].filter { $0 != quarter }, id: \.self) { q in
            Button {
                Task { await model.change { try $0.moveTaxPayment(transactionID: transactionID, to: q) } }
            } label: {
                Text("taxes.moveTo \(FOPTaxes.quarterNumber(q)) \(String(q.prefix(4)))", bundle: #bundle)
            }
        }
    }

    func money(_ minor: Int) -> String { Money.uah(minor).formatted(locale: locale) }

    func grouped(_ iban: String) -> String {
        stride(from: 0, to: iban.count, by: 4).map { i in
            let start = iban.index(iban.startIndex, offsetBy: i)
            return String(iban[start..<(iban.index(start, offsetBy: 4, limitedBy: iban.endIndex) ?? iban.endIndex)])
        }.joined(separator: " ")
    }
}

/// Tap to copy; the icon turns into a check for a moment.
struct CopyRow: View {
    let title: LocalizedStringKey
    let value: String
    var shown: String?
    @State private var copied = false

    var body: some View {
        Button {
            #if os(iOS)
                // The tax id must not reach other devices through Universal Clipboard or linger.
                UIPasteboard.general.setItems(
                    [[UTType.plainText.identifier: value]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
            #else
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            #endif
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title, bundle: #bundle).font(.footnote).foregroundStyle(Color.textSecondary)
                    Text(verbatim: shown ?? value).foregroundStyle(Color.ink).monospacedDigit()
                }
                Spacer(minLength: 8)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(Color.accent)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(value.isEmpty)
        .accessibilityHint(Text("taxes.details.copyHint", bundle: #bundle))
        .accessibilityValue(copied ? Text("taxes.details.copied", bundle: #bundle) : Text(verbatim: ""))
    }
}

struct PaymentRow: View {
    let payment: TaxYear.Payment
    @Environment(\.locale) private var locale

    var body: some View {
        LabeledContent {
            Text(Money.uah(payment.amountMinor).formatted(locale: locale)).monospacedDigit().foregroundStyle(Color.ink)
        } label: {
            Text(payment.paidAt.formatted(.dateTime.day().month(.wide).year().locale(locale)))
            Text(payment.transactionID == nil ? "taxes.payment.typed" : "taxes.payment.fromBank", bundle: #bundle)
        }
        .accessibilityElement(children: .combine)
    }
}

struct RecipientSheet: View {
    let model: TaxesModel
    let type: Taxes.TaxType
    @State private var name: String
    @State private var iban: String
    @State private var edrpou: String
    @State private var purpose: String
    @State private var rnokpp: String
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(model: TaxesModel, type: Taxes.TaxType, recipient: TaxRecipient?, rnokpp: String) {
        self.model = model
        self.type = type
        _name = State(initialValue: recipient?.name ?? "")
        _iban = State(initialValue: recipient?.iban ?? "")
        _edrpou = State(initialValue: recipient?.edrpou ?? "")
        _purpose = State(initialValue: recipient.map(\.purpose).flatMap { $0.isEmpty ? nil : $0 } ?? Taxes.defaultPurpose(type))
        _rnokpp = State(initialValue: rnokpp)
    }

    var body: some View {
        NavigationStack {
            Form {
                WalletSection {
                    TextField(text: $name) { Text("taxes.details.recipient", bundle: #bundle) }
                    TextField(text: $iban) { Text("taxes.details.iban", bundle: #bundle) }
                        .monospaced()
                        .autocorrectionDisabled()
                        #if os(iOS)
                            .textInputAutocapitalization(.characters)
                        #endif
                    TextField(text: $edrpou) { Text("taxes.details.edrpou", bundle: #bundle) }
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                    TextField(text: $purpose, axis: .vertical) { Text("taxes.details.purpose", bundle: #bundle) }
                        .lineLimit(2...5)
                } header: {
                    TaxName(type: type)
                } footer: {
                    Text("taxes.details.purpose.footer", bundle: #bundle)
                }
                WalletSection {
                    TextField(text: $rnokpp) { Text("taxes.details.rnokpp", bundle: #bundle) }
                        #if os(iOS)
                            .keyboardType(.numberPad)
                        #endif
                } footer: {
                    Text("taxes.details.rnokpp.footer", bundle: #bundle)
                }
                if ibanTaken { Text("taxes.details.iban.taken", bundle: #bundle).foregroundStyle(Color.amber) }
                if failed { Text("taxes.saveFailed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
            .navigationTitle(Text("taxes.details", bundle: #bundle))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        let r = TaxRecipient(
                            id: type.rawValue, name: name.trimmingCharacters(in: .whitespaces), iban: Taxes.normalizedIBAN(iban),
                            edrpou: edrpou.trimmingCharacters(in: .whitespaces), purpose: purpose)
                        let code = rnokpp.trimmingCharacters(in: .whitespaces)
                        Task { if await model.change({ try $0.saveTaxRecipient(r, rnokpp: code) }) { dismiss() } else { failed = true } }
                    }
                    .disabled(Taxes.normalizedIBAN(iban).isEmpty || ibanTaken)
                }
            }
        }
    }

    /// Card payments are matched to a tax by IBAN, so each tax needs its own.
    var ibanTaken: Bool {
        let typed = Taxes.normalizedIBAN(iban)
        guard !typed.isEmpty, let recipients = model.data?.recipients else { return false }
        return recipients.contains { $0.key != type && Taxes.normalizedIBAN($0.value.iban) == typed }
    }
}

/// A payment made outside the FOP card, typed by hand.
struct PaymentSheet: View {
    let model: TaxesModel
    let quarter: String
    let type: Taxes.TaxType
    @State private var amount = ""
    @State private var paidAt = Date()
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack {
            Form {
                WalletSection {
                    LabeledContent {
                        TextField(text: $amount) { Text("taxes.payment.amount", bundle: #bundle) }
                            .multilineTextAlignment(.trailing)
                            #if os(iOS)
                                .keyboardType(.decimalPad)
                            #endif
                    } label: {
                        Text("taxes.payment.amount", bundle: #bundle)
                    }
                    DatePicker(selection: $paidAt, in: ...Date(), displayedComponents: .date) { Text("taxes.payment.date", bundle: #bundle) }
                } header: {
                    TaxName(type: type)
                }
                if failed { Text("taxes.saveFailed", bundle: #bundle).foregroundStyle(Color.amber) }
            }
            .navigationTitle(Text("taxes.addPayment", bundle: #bundle))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        guard let minor = parsed else { return }
                        let (quarter, type, paidAt) = (quarter, type, paidAt)
                        Task {
                            let ok = await model.change { try $0.addTaxPayment(quarter: quarter, type: type, amountMinor: minor, paidAt: paidAt) }
                            if ok { dismiss() } else { failed = true }
                        }
                    }
                    .disabled(parsed == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }

    var parsed: Int? { Money.parse(amount, currency: "UAH", locale: locale).flatMap { $0 > 0 ? $0 : nil } }
}
