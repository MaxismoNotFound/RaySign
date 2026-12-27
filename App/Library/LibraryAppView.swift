import RaySignKit
import SwiftUI

struct LibraryAppView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var asksRemoval = false

    var body: some View {
        if let app = model.library.app(id) {
            let listing = model.appStore[app.metadata.bundleIdentifier]
            let hasFiles = model.library.ipa(for: app) != nil || model.installable(app) != nil
            let redownload = hasFiles ? nil : Result { try Redownload.find(app, sources: model.sources.sources, catalogs: model.sources.catalogs) }
            List {
                Section {
                    if let banner = listing?.banner { AppStoreBanner(url: banner).clipShape(.rect(cornerRadius: 24)).padding(.bottom, Space.large) }
                    AppHeader(icon: model.library.icon(for: app), title: app.metadata.name, subtitle: app.metadata.versionText) {
                        if let record = model.installable(app) {
                            InstallButton(record: record)
                        } else if model.library.ipa(for: app) != nil {
                            Button("Sign") { model.startSigning(app) }.disabled(app.isEncrypted).accessibilityLabel("Sign this app")
                        } else if case .success(let redownload) = redownload {
                            ResignButton(app: app, redownload: redownload)
                        }
                    }
                    if case .failure(let problem) = redownload {
                        Text(problem.localizedDescription).font(.subheadline).foregroundStyle(.secondary).padding(.top, Space.medium)
                    }
                    if app.isEncrypted {
                        Label("Encrypted by the App Store, so it can't be re-signed.", systemImage: "lock.fill").foregroundStyle(.red)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                if let listing, !listing.screenshots.isEmpty {
                    Section { Screenshots(urls: listing.screenshots).scrollClipDisabled() }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                Group {
                    history(app)
                    if let listing { Section("App Store") { AppStoreFacts(listing: listing) } }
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
                    Section { InstalledButton(app: app) }
                    Section { Button("Remove from library", systemImage: "trash", role: .destructive) { asksRemoval = true } }
                }
                .blurredRows()
            }
            .blurredScreen()
            .animates(app.history.map(\.id))
            .animates(listing)
            .task { model.appStore.load(app.metadata.bundleIdentifier) }
            .navigationTitle(app.metadata.name)
            .navigationBarTitleDisplayMode(.inline)
            .confirmsRemoval(of: app, isPresented: $asksRemoval) { dismiss() }
        } else {
            ContentUnavailableView("Not in your library", systemImage: "books.vertical")
        }
    }

    @ViewBuilder private func history(_ app: LibraryApp) -> some View {
        Section("Signing history") {
            if app.history.isEmpty { Text("Not signed yet.").foregroundStyle(.secondary) }
            // Until then, the button at the top signs it.
            if model.installable(app) != nil, model.library.ipa(for: app) != nil {
                Button("Sign again", systemImage: "signature") { model.startSigning(app) }
            }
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
                            .accessibilityLabel(record.signedApp == nil ? "Failed" : record.isSigned ? "Signed" : "Modified")
                    }
                }
            }
        }
    }
}

extension View {
    /// Asks what to delete before an app leaves the library. `onRemoval` runs once nothing of it is left.
    func confirmsRemoval(of app: LibraryApp, isPresented: Binding<Bool>, onRemoval: @escaping () -> Void = {}) -> some View {
        modifier(ConfirmsRemoval(app: app, isPresented: isPresented, onRemoval: onRemoval))
    }
}

private struct ConfirmsRemoval: ViewModifier {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    @Binding var isPresented: Bool
    let onRemoval: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("Remove \(app.metadata.name)?", isPresented: $isPresented, titleVisibility: .visible) {
            if model.library.ipa(for: app) != nil {
                Button("Delete files, keep the record") { remove(keepingRecord: true) }
            }
            Button(hasFiles ? "Delete everything" : "Remove the record", role: .destructive) { remove(keepingRecord: false) }
        } message: {
            Text(hasFiles
                ? "This deletes the imported IPA and every signed copy stored in RaySign. Copies you exported aren't affected."
                : "Its files are already deleted. This removes only the entry and its signing history.")
        }
    }

    private var hasFiles: Bool {
        model.library.ipa(for: app) != nil || app.history.contains { model.library.signedIPA(for: $0) != nil }
    }

    private func remove(keepingRecord: Bool) {
        do {
            try model.library.remove(app.id, keepingRecord: keepingRecord)
            if !keepingRecord { onRemoval() }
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
            Group {
                switch record.outcome {
                case .succeeded(let signed):
                    Section {
                        LabeledContent("Name", value: signed.metadata.name)
                        LabeledContent("Version", value: signed.metadata.versionText)
                        Fact("Bundle identifier", signed.metadata.bundleIdentifier)
                        if model.library.signedIPA(for: record) != nil {
                            InstallButton(record: record, isFilled: false)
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
                            model.startSigning(app, configuration: record.configuration)
                        }
                    }
                }
                Section {
                    DeleteButton(title: "Delete this entry", message: "The signed IPA stored in RaySign is deleted too.") {
                        do { try model.library.removeRecord(record.id, from: app.id); dismiss() } catch { model.report("The entry couldn't be deleted", error) }
                    }
                }
            }
            .blurredRows()
        }
        .blurredScreen()
        .navigationTitle(record.signedApp == nil ? "Failed signing" : record.isSigned ? "Signed app" : "Modified app")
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
