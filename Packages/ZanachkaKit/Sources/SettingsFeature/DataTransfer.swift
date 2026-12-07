import DesignSystem
import Store
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let sealedExport = UTType(filenameExtension: ExportSeal.fileExtension, conformingTo: .data) ?? .data
}

struct ExportDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText, .sealedExport]
    var data: Data
    var type: UTType

    init(data: Data, type: UTType) {
        self.data = data
        self.type = type
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        type = configuration.contentType
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// JSON with everything except the token, optionally under a password, or CSV of the rows.
struct ExportSection: View {
    let store: Store
    @State private var asCSV = false
    @State private var password = ""
    @State private var confirm = ""
    @State private var document: ExportDocument?
    @State private var working = false
    @State private var failed = false

    var body: some View {
        WalletSection {
            Picker(selection: $asCSV) {
                Text("settings.export.json", bundle: #bundle).tag(false)
                Text("settings.export.csv", bundle: #bundle).tag(true)
            } label: {
                Text("settings.export.format", bundle: #bundle)
            }
            if !asCSV {
                SecureField(text: $password) { Text("settings.export.password", bundle: #bundle) }
                if !password.isEmpty {
                    SecureField(text: $confirm) { Text("settings.export.confirm", bundle: #bundle) }
                }
            }
            Button {
                Task { await prepare() }
            } label: {
                HStack {
                    Text("settings.export.button", bundle: #bundle)
                    if working { Spacer(); ProgressView() }
                }
            }
            .disabled(working || !passwordReady)
            .fileExporter(
                isPresented: Binding(get: { document != nil }, set: { if !$0 { document = nil } }),
                document: document, contentType: document?.type ?? .json,
                defaultFilename: "Zanachka \(Date().formatted(.iso8601.year().month().day()))"
            ) { result in
                if case .failure = result { failed = true }
            }
        } header: {
            Text("settings.export", bundle: #bundle)
        } footer: {
            if failed {
                Text("settings.export.failed", bundle: #bundle).foregroundStyle(Color.amber)
            } else if !passwordReady {
                Text("settings.export.password.rule", bundle: #bundle).foregroundStyle(Color.amber)
            } else if asCSV {
                Text("settings.export.footer.csv", bundle: #bundle)
            } else {
                Text("settings.export.footer.json", bundle: #bundle)
            }
        }
    }

    /// No password, CSV, or a password that passes `ExportSeal.acceptable`.
    private var passwordReady: Bool {
        asCSV || password.isEmpty || ExportSeal.acceptable(password, confirm: confirm)
    }

    private func prepare() async {
        working = true
        failed = false
        let (asCSV, password) = (asCSV, password)
        do {
            document = try await store.perform { s in
                if asCSV { return ExportDocument(data: Data(try s.exportCSV().utf8), type: .commaSeparatedText) }
                let json = try s.exportFile().json()
                if password.isEmpty { return ExportDocument(data: json, type: .json) }
                return ExportDocument(data: try ExportSeal.seal(json, password: password), type: .sealedExport)
            }
        } catch {
            failed = true
        }
        working = false
    }
}
