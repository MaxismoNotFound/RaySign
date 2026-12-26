import RaySignKit
import SwiftUI

struct LibraryAppView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var asksRemoval = false

    var body: some View {
        if let app = model.library.app(id) {
            List {
                Section {
                    AppRow(icon: model.library.icon(for: app), title: app.metadata.name) { Text(app.metadata.versionText) }
                    if model.library.ipa(for: app) != nil {
                        Button("Sign this app", systemImage: "signature") { model.startSigning(app) }.disabled(app.isEncrypted)
                    }
                    if app.isEncrypted {
                        Label("Encrypted by the App Store, so it can't be re-signed.", systemImage: "lock.fill").foregroundStyle(.red)
                    }
                }
                history(app)
                Section("Information") {
                    Fact("Bundle identifier", app.metadata.bundleIdentifier)
                    Fact("Minimum iOS", app.metadata.minimumOSVersion)
                    LabeledContent("IPA size", value: app.archiveSize.fileSize)
                    LabeledContent("Imported") { Text(app.importedAt, style: .date) }
                    LabeledContent("From", value: app.origin?.sourceName ?? "Files")
                }
                if !app.nested.isEmpty {
                    Section("Contains") {
                        ForEach(app.nested) { bundle in
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bundle.name)
                                    Text(bundle.bundleIdentifier).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: bundle.kind.symbol) }
                        }
                    }
                }
                Section { Button("Remove from library", systemImage: "trash", role: .destructive) { asksRemoval = true } }
            }
            .navigationTitle(app.metadata.name)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Remove \(app.metadata.name)?", isPresented: $asksRemoval, titleVisibility: .visible) {
                if model.library.ipa(for: app) != nil {
                    Button("Delete files, keep the record") { remove(keepingRecord: true) }
                }
                Button("Delete everything", role: .destructive) { remove(keepingRecord: false) }
            } message: {
                Text("This deletes the imported IPA and every signed copy stored in RaySign. Copies you exported aren't affected.")
            }
        } else {
            ContentUnavailableView("Not in your library", systemImage: "books.vertical")
        }
    }

    @ViewBuilder private func history(_ app: LibraryApp) -> some View {
        Section("Signing history") {
            if app.history.isEmpty { Text("Not signed yet.").foregroundStyle(.secondary) }
            ForEach(app.history) { record in
                NavigationLink {
                    SigningRecordView(app: app, record: record)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.date, format: .dateTime.day().month().year().hour().minute())
                            Text(record.certificateName).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: record.signedApp == nil ? "xmark.octagon.fill" : "checkmark.seal.fill")
                            .foregroundStyle(record.signedApp == nil ? .red : .green)
                            .accessibilityLabel(record.signedApp == nil ? "Failed" : "Signed")
                    }
                }
            }
        }
    }

    private func remove(keepingRecord: Bool) {
        do {
            try model.library.remove(id, keepingRecord: keepingRecord)
            if !keepingRecord { dismiss() }
        } catch { model.report("The app couldn't be removed", error) }
    }
}

struct SigningRecordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let app: LibraryApp
    let record: SigningRecord

    var body: some View {
        List {
            switch record.outcome {
            case .succeeded(let signed):
                Section {
                    LabeledContent("Name", value: signed.metadata.name)
                    LabeledContent("Version", value: signed.metadata.versionText)
                    Fact("Bundle identifier", signed.metadata.bundleIdentifier)
                    if model.library.signedIPA(for: record) != nil {
                        InstallButton(record: record)
                        ExportButton(record: record)
                    } else {
                        Text("The signed IPA was deleted.").foregroundStyle(.secondary)
                    }
                }
                SignedAppFacts(app: signed)
            case .failed(let reason):
                Section("Why it failed") { Text(reason).textSelection(.enabled) }
            }
            Section("Configuration") {
                Fact("Certificate", record.certificateName)
                Fact("Profile", record.profileName)
                LabeledContent("Entitlements", value: record.configuration.options.entitlements == .matchApp ? "Match the app" : "Everything in the profile")
                if model.library.ipa(for: app) != nil {
                    Button("Use this configuration again", systemImage: "arrow.counterclockwise") {
                        model.signing.select(app, configuration: record.configuration)
                        model.showsLibrary = false
                        model.tab = .sign
                    }
                }
            }
            Section {
                DeleteButton(title: "Delete this entry", message: "The signed IPA stored in RaySign is deleted too.") {
                    do { try model.library.removeRecord(record.id, from: app.id); dismiss() } catch { model.report("The entry couldn't be deleted", error) }
                }
            }
        }
        .navigationTitle(record.signedApp == nil ? "Failed signing" : "Signed app")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension NestedBundle.Kind {
    var symbol: String {
        switch self {
        case .appExtension: "puzzlepiece.extension"
        case .watchApp: "applewatch"
        case .framework: "shippingbox"
        }
    }
}
