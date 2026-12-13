import DesignSystem
import Domain
import Store
import SwiftUI

/// The bank dropped a payment the user had decided on; nothing is removed until the user says so.
struct VanishedCard: View {
    let payment: VanishedPayment
    let remove: () -> Void
    let keep: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text("vanished.title", bundle: #bundle).font(.headline) } icon: { Image(systemName: "questionmark.circle") }
                .foregroundStyle(Color.amber)
            Text(verbatim: "\(payment.description), \(amount), \(payment.occurredAt.formatted(.dateTime.day().month()))")
                .foregroundStyle(Color.ink)
            decision.font(.footnote).foregroundStyle(Color.textSecondary)
            Text("vanished.note", bundle: #bundle).font(.footnote).foregroundStyle(Color.textSecondary)
            HStack {
                Button(role: .destructive, action: remove) { Text("vanished.remove", bundle: #bundle) }
                    .buttonStyle(.bordered)
                Button(action: keep) { Text("vanished.keep", bundle: #bundle) }
                    .buttonStyle(.glassProminent)
                    .foregroundStyle(Color.onAccent)
                    .tint(Color.accent)
            }
        }
        .padding(.vertical, 4)
    }

    var amount: String { Money(minor: abs(payment.amountMinor), currency: payment.currency).formatted(locale: locale) }

    @ViewBuilder var decision: some View {
        if let holding = payment.holdingName {
            Text("vanished.withdrawal \(holding)", bundle: #bundle)
        } else if let key = payment.categoryKey {
            Text("vanished.category \(CategoryStyle.name(key))", bundle: #bundle)
        }
    }
}

/// Two devices decided differently offline; the user picks the one that is right.
struct ConflictRow: View {
    let conflict: DecisionConflict
    let choose: (DecisionConflict.Option) -> Void
    @State private var choosing = false
    @Environment(\.locale) private var locale

    var body: some View {
        Button { choosing = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(conflict.description), \(amount)").foregroundStyle(Color.ink)
                    Text(conflict.occurredAt, format: .dateTime.day().month()).font(.footnote).foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Text("conflict.choose", bundle: #bundle).foregroundStyle(Color.accent)
            }
        }
        .confirmationDialog(Text("conflict.question", bundle: #bundle), isPresented: $choosing, titleVisibility: .visible) {
            ForEach(conflict.options) { option in
                Button { choose(option) } label: { label(option) }
            }
        }
    }

    var amount: String { Money(minor: abs(conflict.amountMinor), currency: conflict.currency).formatted(locale: locale) }

    func label(_ option: DecisionConflict.Option) -> Text {
        switch option.choice {
        case .category(let key?, _): Text(CategoryStyle.name(key))
        case .category(nil, Kind.transfer.rawValue?): Text("row.transfer", bundle: #bundle)
        case .category: Text("row.unsorted", bundle: #bundle)
        case .withdrawal(_, _, let name?, _): Text("conflict.withdrawal \(name)", bundle: #bundle)
        case .withdrawal: Text("conflict.notWithdrawal", bundle: #bundle)
        }
    }
}
