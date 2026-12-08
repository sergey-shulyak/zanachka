import DesignSystem
import HomeWidgets
import Intelligence
import MonoAPI
import OnboardingFeature
import Store
import SwiftUI
import TaxesFeature

/// The Settings sheet, grouped by intent: bank, privacy and security, features, data, language.
public struct SettingsView: View {
    @Binding var faceID: Bool
    /// False when loading failed.
    let loadOlder: (() async -> Bool)?
    let cloud: CloudSync?
    let store: Store?
    let extraSections: (@MainActor (Store) -> AnyView)?
    /// True once a bank was connected here (the caller starts the first sync), false once it was removed.
    let bankChanged: ((Bool) -> Void)?
    @State private var connected: Bool?
    @State private var cloudFailed = false
    @State private var loading = false
    @State private var loadFailed = false
    @State private var confirmingDisconnect = false
    @AppStorage(AppleIntelligence.settingKey) private var usesAppleIntelligence = false
    @AppStorage(WidgetSnapshot.amountsSettingKey) private var widgetAmounts = false
    @AppStorage(FOPTaxes.settingKey) private var fopTaxes = false
    @AppStorage(Appearance.lightKey, store: Appearance.defaults) private var light = Palette.paper
    @AppStorage(Appearance.darkKey, store: Appearance.defaults) private var dark = Palette.leather
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    public init(
        faceID: Binding<Bool>, loadOlder: (() async -> Bool)?, cloud: CloudSync? = nil, store: Store? = nil,
        extraSections: (@MainActor (Store) -> AnyView)? = nil, bankChanged: ((Bool) -> Void)? = nil
    ) {
        _faceID = faceID
        self.loadOlder = loadOlder
        self.cloud = cloud
        self.store = store
        self.extraSections = extraSections
        self.bankChanged = bankChanged
    }

    public var body: some View {
        NavigationStack {
            WalletForm {
                bank
                privacy
                features
                data
                WalletSection {
                    NavigationLink { AppearanceSettings() } label: {
                        LabeledContent {
                            Text(verbatim: "\(light.name) · \(dark.name)")
                        } label: {
                            Text("settings.appearance", bundle: #bundle)
                        }
                    }
                    #if os(iOS)
                        Button {
                            openURL(URL(string: UIApplication.openSettingsURLString)!)
                        } label: {
                            Text("settings.language", bundle: #bundle)
                        }
                    #endif
                } footer: {
                    #if os(iOS)
                        Text("settings.language.footer", bundle: #bundle)
                    #endif
                }
                about
            }
            // Colours resolve when a view is built, so a new palette rebuilds the form but not the stack above it.
            .id("\(light.rawValue)-\(dark.rawValue)")
            .navigationTitle(Text("settings.title", bundle: #bundle))
            .inlineTitleAtAccessibilitySizes()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            .task { connected = await Connection.isConnected() }
            .confirmationDialog(Text("settings.disconnect.confirm", bundle: #bundle), isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                Button(role: .destructive) {
                    Task {
                        await Connection.disconnect()
                        SyncChoice.clear()
                        connected = false
                        bankChanged?(false)
                    }
                } label: {
                    Text("settings.disconnect", bundle: #bundle)
                }
            } message: {
                Text("settings.disconnect.message", bundle: #bundle)
            }
        }
    }
}

extension SettingsView {
    @ViewBuilder private var bank: some View {
        WalletSection {
            if connected == true {
                LabeledContent {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accent)
                } label: {
                    Text("settings.connected", bundle: #bundle)
                }
                NavigationLink { AccountsSettings() } label: { Text("settings.accounts", bundle: #bundle) }
                NavigationLink {
                    TokenEntryView { info in
                        SyncChoice.keep(Set(info.accounts.map(\.id)))
                        connected = true
                    }
                } label: {
                    Text("settings.replaceToken", bundle: #bundle)
                }
                Button(role: .destructive) { confirmingDisconnect = true } label: {
                    Text("settings.disconnect", bundle: #bundle)
                }
            } else if connected == false {
                NavigationLink {
                    ConnectBankView {
                        connected = true
                        bankChanged?(true)
                    }
                } label: {
                    Text("settings.connect", bundle: #bundle)
                }
            }
        } header: {
            Text("settings.group.bank", bundle: #bundle)
        } footer: {
            if connected == false { Text("settings.connect.footer", bundle: #bundle) }
        }
    }

    /// Several sections so each control keeps its own footer; the group header sits on the first.
    @ViewBuilder private var privacy: some View {
        WalletSection {
            Label {
                Text("settings.protection", bundle: #bundle)
            } icon: {
                Image(systemName: "lock.shield").foregroundStyle(Color.accent)
            }
            Toggle(isOn: $faceID) { Text("settings.faceID", bundle: #bundle) }
                .tint(Color.accent)
        } header: {
            Text("settings.group.privacy", bundle: #bundle)
        } footer: {
            Text("settings.faceID.footer", bundle: #bundle)
        }
        if let cloud {
            WalletSection {
                Toggle(isOn: Binding(get: { cloud.isEnabled }, set: { on in
                    Task {
                        do { try await cloud.setEnabled(on); cloudFailed = false } catch { cloudFailed = true }
                    }
                })) {
                    Text("settings.icloud", bundle: #bundle)
                }
                .tint(Color.accent)
            } footer: {
                if cloudFailed {
                    Text("settings.icloud.failed", bundle: #bundle).foregroundStyle(Color.amber)
                } else {
                    Text("settings.icloud.footer", bundle: #bundle)
                }
            }
        }
        #if os(iOS)
            WalletSection {
                Toggle(isOn: $widgetAmounts) { Text("settings.widgetAmounts", bundle: #bundle) }
                    .tint(Color.accent)
            } footer: {
                Text("settings.widgetAmounts.footer", bundle: #bundle)
            }
        #endif
    }

    @ViewBuilder private var features: some View {
        let support = AppleIntelligence.support
        if support != .notEligible {
            WalletSection {
                Toggle(isOn: $usesAppleIntelligence) {
                    Label { Text("settings.ai", bundle: #bundle) } icon: { Image(systemName: "apple.intelligence") }
                }
                .tint(Color.accent)
            } header: {
                Text("settings.group.features", bundle: #bundle)
            } footer: {
                switch support {
                case .turnedOff: Text("settings.ai.turnedOff", bundle: #bundle).foregroundStyle(Color.amber)
                case .notReady: Text("settings.ai.notReady", bundle: #bundle)
                case .available, .notEligible: Text("settings.ai.footer", bundle: #bundle)
                }
            }
        }
        WalletSection {
            Toggle(isOn: $fopTaxes) {
                Label { Text("settings.fopTaxes", bundle: #bundle) } icon: { Image(systemName: "building.columns") }
            }
            .tint(Color.accent)
        } header: {
            if support == .notEligible { Text("settings.group.features", bundle: #bundle) }
        } footer: {
            Text("settings.fopTaxes.footer", bundle: #bundle)
        }
    }

    @ViewBuilder private var data: some View {
        if connected == true, let loadOlder {
            WalletSection {
                Button {
                    loading = true
                    loadFailed = false
                    Task {
                        loadFailed = !(await loadOlder())
                        loading = false
                    }
                } label: {
                    HStack {
                        Text("settings.loadOlder", bundle: #bundle)
                        if loading { Spacer(); ProgressView() }
                    }
                }
                .disabled(loading)
            } header: {
                Text("settings.group.data", bundle: #bundle)
            } footer: {
                if loadFailed {
                    Text("settings.loadOlder.failed", bundle: #bundle).foregroundStyle(Color.amber)
                } else {
                    Text("settings.loadOlder.footer", bundle: #bundle)
                }
            }
        }
        if let store {
            ExportSection(store: store)
            extraSections?(store)
        }
    }
}

extension SettingsView {
    /// Placeholder until the public repo exists; the privacy policy and support links point into it.
    static let repo = URL(string: "https://github.com/sergey-shulyak/zanachka")!

    @ViewBuilder private var about: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        WalletSection {
            LabeledContent {
                Text("settings.about.versionValue \(version) \(build)", bundle: #bundle)
            } label: {
                Text("settings.about.version", bundle: #bundle)
            }
            Link(destination: Self.repo.appending(path: "blob/main/PRIVACY.md")) {
                Text("settings.about.privacy", bundle: #bundle)
            }
            Link(destination: Self.repo) {
                Text("settings.about.source", bundle: #bundle)
            }
            Link(destination: Self.repo.appending(path: "issues")) {
                Text("settings.about.feedback", bundle: #bundle)
            }
        } header: {
            Text("settings.group.about", bundle: #bundle)
        } footer: {
            Text("settings.about.licence", bundle: #bundle)
        }
    }
}

/// Loads the account list with one request; monobank allows one a minute.
struct AccountsSettings: View {
    @State private var accounts: [MonobankAccount]?
    @State private var selection: Set<String> = []
    @State private var error: MonobankError?

    var body: some View {
        WalletForm {
            if let accounts {
                AccountPicker(accounts: accounts, selection: $selection)
            } else if let error {
                Section { ConnectionError(error).foregroundStyle(Color.amber) }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .navigationTitle(Text("settings.accounts", bundle: #bundle))
        .task {
            do throws(MonobankError) {
                let info = try await Connection.clientInfo()
                selection = SyncChoice.selection(of: info.accounts.map(\.id))
                accounts = info.accounts
            } catch {
                self.error = error
            }
        }
        .onChange(of: selection) { _, new in
            if accounts != nil, !new.isEmpty { SyncChoice.save(new) }
        }
    }
}

#Preview("Settings") {
    SettingsView(faceID: .constant(false), loadOlder: nil, store: try! .sample())
}

#Preview("Settings, uk, largest text") {
    SettingsView(faceID: .constant(false), loadOlder: nil, store: try! .sample())
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}
