import DesignSystem
import Domain
import MonoAPI
import Store
import SwiftUI

/// Cards to sync, all on by default; jars always show in Savings.
public struct AccountPicker: View {
    let accounts: [MonobankAccount]
    @Binding var selection: Set<String>
    @Environment(\.locale) private var locale

    public init(accounts: [MonobankAccount], selection: Binding<Set<String>>) {
        self.accounts = accounts
        _selection = selection
    }

    public var body: some View {
        WalletSection {
            ForEach(accounts, id: \.id) { a in
                Toggle(isOn: Binding(
                    get: { selection.contains(a.id) },
                    set: { on in if on { selection.insert(a.id) } else { selection.remove(a.id) } }
                )) {
                    let currency = CurrencyCode.letters(a.currencyCode)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Store.monoCardName(type: a.type, currency: currency)).foregroundStyle(Color.ink)
                        Text(Money(minor: a.balance, currency: currency).formatted(locale: locale))
                            .font(.footnote)
                            .foregroundStyle(Color.textSecondary)
                            .monospacedDigit()
                            .fontDesign(.rounded)
                    }
                }
                .tint(Color.accent)
            }
        } footer: {
            Text("accounts.footer", bundle: #bundle)
        }
    }
}
