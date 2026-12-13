import DesignSystem
import MonoAPI
import SwiftUI

/// The user types the token here; it goes from the field to the Keychain and is never shown or logged.
public struct TokenEntryView: View {
    let onConnected: (ClientInfo) -> Void
    @State private var token = ""
    @State private var checking = false
    @State private var error: MonobankError?
    @State private var saveFailed = false

    public init(onConnected: @escaping (ClientInfo) -> Void) { self.onConnected = onConnected }

    public var body: some View {
        WalletForm {
            WalletSection {
                Text("connect.step1.body", bundle: #bundle)
                Link(destination: URL(string: "https://api.monobank.ua/")!) {
                    Label { Text("connect.getToken", bundle: #bundle) } icon: { Image(systemName: "safari") }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.onAccent)
                .tint(Color.accent)
            } header: {
                stepHeader("connect.step1.title")
            }
            WalletSection {
                Text("connect.step2.body", bundle: #bundle)
            } header: {
                stepHeader("connect.step2.title")
            }
            WalletSection {
                #if os(iOS)
                    // A plain button so it can match the others; iOS asks to allow the paste, as banking apps do.
                    Button {
                        guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else { return }
                        token = pasted
                        connect()
                    } label: {
                        Label { Text("connect.paste", bundle: #bundle) } icon: { Image(systemName: "doc.on.clipboard") }
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.accent)
                    .disabled(checking)
                #endif
                tokenField
                Button(action: connect) {
                    HStack(spacing: 8) {
                        Text("connect.action", bundle: #bundle)
                        if checking { ProgressView().tint(Color.onAccent) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.onAccent)
                .buttonBorderShape(.capsule)
                .tint(Color.accent)
                .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty || checking)
            } header: {
                stepHeader("connect.step3.title")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("connect.privacy", bundle: #bundle)
                    NotAffiliatedNote()
                }
            }
            if let error {
                Section { ConnectionError(error).foregroundStyle(Color.amber) }
            } else if saveFailed {
                Section { Text("connect.error.save", bundle: #bundle).foregroundStyle(Color.amber) }
            }
        }
        .navigationTitle(Text("connect.title", bundle: #bundle))
    }

    private var tokenField: some View {
        // Not a password: AutoFill would offer to save the token to iCloud Keychain, off this device.
        SecureField(text: $token) { Text("connect.field", bundle: #bundle) }
            .textContentType(.oneTimeCode)
            .privacySensitive()
            .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
    }

    private func stepHeader(_ key: LocalizedStringKey) -> some View {
        Text(key, bundle: #bundle)
            .font(.headline)
            .foregroundStyle(Color.ink)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private func connect() {
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        checking = true
        error = nil
        saveFailed = false
        Task {
            defer { checking = false }
            do throws(MonobankError) {
                let info = try await Connection.check(typed)
                do { try await Connection.save(typed) } catch {
                    saveFailed = true
                    return
                }
                token = ""
                onConnected(info)
            } catch {
                self.error = error
            }
        }
    }
}

#Preview("Connect") {
    NavigationStack { TokenEntryView { _ in } }
}

#Preview("Connect, uk, largest text") {
    NavigationStack { TokenEntryView { _ in } }
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}
