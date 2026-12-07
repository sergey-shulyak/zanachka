import DesignSystem
import Store
import SwiftUI
import UniformTypeIdentifiers

/// Internal TestFlight builds only: reads an export of this app or the web app's full export.
public struct ImportSection: View {
    let store: Store
    @State private var picking = false
    @State private var sealed: Data?
    @State private var password = ""
    @State private var pending: ExportFile?
    @State private var unmatched: [Account] = []
    @State private var local: [Account] = []
    /// Unmatched file account id to a local account id; empty adds it as a separate account.
    @State private var choices: [String: String] = [:]
    @State private var outcome: Outcome?

    enum Outcome {
        case done(ImportReport)
        case failed(TransferError?)
    }

    public init(store: Store) { self.store = store }

    public var body: some View {
        WalletSection {
            Button { picking = true } label: { Text("import.button", bundle: #bundle) }
                .fileImporter(isPresented: $picking, allowedContentTypes: [.json, UTType(filenameExtension: ExportSeal.fileExtension, conformingTo: .data) ?? .data, .data]) { result in
                    guard case let .success(url) = result else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { return outcome = .failed(nil) }
                    if ExportSeal.isSealed(data) { sealed = data } else { Task { await read(data) } }
                }
        } header: {
            Text("import", bundle: #bundle)
        } footer: {
            Text("import.footer", bundle: #bundle)
        }
        .alert(Text("import.password", bundle: #bundle), isPresented: Binding(get: { sealed != nil }, set: { if !$0 { sealed = nil } })) {
            SecureField(text: $password) { Text("import.password.field", bundle: #bundle) }
            Button(role: .cancel) { password = "" }
            Button(role: .confirm) {
                guard let data = sealed else { return }
                let pw = password
                password = ""
                Task {
                    do { await read(try ExportSeal.open(data, password: pw)) } catch { outcome = .failed(error as? TransferError) }
                }
            }
        }
        .sheet(isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            NavigationStack {
                Form {
                    WalletSection {
                        ForEach(unmatched) { a in
                            Picker(selection: Binding(get: { choices[a.id] ?? "" }, set: { choices[a.id] = $0 })) {
                                Text("import.separate", bundle: #bundle).tag("")
                                ForEach(local) { l in Text(verbatim: Self.name(l)).tag(l.id) }
                            } label: {
                                Text(verbatim: Self.name(a))
                            }
                        }
                    } footer: {
                        Text("import.accounts.footer", bundle: #bundle)
                    }
                }
                .navigationTitle(Text("import.accounts", bundle: #bundle))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { pending = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) {
                            guard let file = pending else { return }
                            pending = nil
                            let picked = Dictionary(uniqueKeysWithValues: unmatched.map { ($0.id, choices[$0.id].flatMap { $0.isEmpty ? nil : $0 }) })
                            Task { await run(file, choices: picked) }
                        }
                    }
                }
            }
        }
        .alert(
            outcomeTitle, isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } }), presenting: outcome
        ) { _ in
        } message: { outcome in
            switch outcome {
            case let .done(report):
                if report.changed > 0 {
                    let done = String(localized: "import.done.message \(report.added) \(report.matched) \(report.unconvertedRules)", bundle: .module)
                    let changed = String(localized: "import.changed \(report.changed)", bundle: .module)
                    Text(verbatim: "\(done) \(changed)")
                } else {
                    Text("import.done.message \(report.added) \(report.matched) \(report.unconvertedRules)", bundle: #bundle)
                }
            case let .failed(error):
                Self.message(error)
            }
        }
    }

    private var outcomeTitle: Text {
        if case .done = outcome { Text("import.done", bundle: #bundle) } else { Text("import.failed", bundle: #bundle) }
    }

    private func read(_ data: Data) async {
        do {
            let file = try ExportFile.decode(data)
            let (missing, accounts) = try await store.perform { s in (try s.unmatchedAccounts(in: file), try s.accounts()) }
            if missing.isEmpty { return await run(file, choices: [:]) }
            unmatched = missing
            local = accounts.filter { $0.bank == "monobank" }
            choices = [:]
            pending = file
        } catch {
            outcome = .failed(error as? TransferError)
        }
    }

    private func run(_ file: ExportFile, choices: [String: String?]) async {
        do {
            outcome = .done(try await store.perform { try $0.importFile(file, choices: choices) })
        } catch {
            outcome = .failed(error as? TransferError)
        }
    }

    static func name(_ a: Account) -> String {
        let name = a.kind == "card" ? Store.monoCardName(type: a.title, currency: a.currency) : a.title
        return a.iban.map { "\(name) ···\($0.suffix(4))" } ?? name
    }

    static func message(_ error: TransferError?) -> Text {
        switch error {
        case .wrongPassword: Text("import.wrongPassword", bundle: #bundle)
        case .totalsMismatch: Text("import.mismatch", bundle: #bundle)
        case .newerFormat: Text("import.newer", bundle: #bundle)
        default: Text("import.unreadable", bundle: #bundle)
        }
    }
}
