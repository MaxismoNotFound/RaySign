import RaySignKit
import SwiftUI

/// Every IPA the user imported or downloaded from a source.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var picksFile = false
    @State private var search = ""
    /// Not in the row, which moves to the other category when the installation ends.
    @State private var installs: SigningRecord?

    var body: some View {
        NavigationStack {
            Group {
                if model.library.apps.isEmpty, !model.isImporting {
                    ContentUnavailableView {
                        Label("Your library is empty", systemImage: "books.vertical").bouncesOnAppear()
                    } description: {
                        Text("Import an IPA from Files, or download an app from a source.")
                    } actions: {
                        Button("Import IPA") { picksFile = true }.primaryActionStyle()
                    }
                } else {
                    let apps = model.library.apps.filter(matches)
                    List {
                        Group {
                            if model.isImporting { HStack(spacing: Space.medium) { ProgressView(); Text("Checking the app…") } }
                            category("Installed", apps.filter { $0.installation != nil })
                            category("Not installed", apps.filter { $0.installation == nil })
                            Section {} footer: {
                                Text("IPA files use \(model.library.storageUsed.fileSize).\n\nAn app counts as installed once iOS has finished installing it from RaySign. iOS doesn't tell RaySign when you delete it, so swipe an app to move it yourself.")
                            }
                        }
                        .blurredRows()
                    }
                    .searchable(text: $search)
                }
            }
            .blurredScreen()
            .animates(model.library.apps.filter(matches))
            .animates(model.isImporting)
            .navigationTitle("Library")
            .navigationDestination(for: UUID.self) { LibraryAppView(id: $0).zooms(from: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Import IPA", systemImage: "plus") { picksFile = true }.disabled(model.isImporting)
                }
            }
            .filePicker(isPresented: $picksFile, types: [.ipa]) { urls in
                for url in urls { await model.importIPA(url) }
            }
        }
        .zoomScope()
        .sheet(item: $installs) { record in
            if let app = record.signedApp { InstallView(record: record, app: app.metadata) }
        }
    }

    @ViewBuilder private func category(_ title: LocalizedStringKey, _ apps: [LibraryApp]) -> some View {
        if !apps.isEmpty {
            Section(title) {
                ForEach(apps) { LibraryRow(app: $0, installs: $installs) }
            }
        }
    }

    private func matches(_ app: LibraryApp) -> Bool {
        search.isEmpty || app.metadata.name.localizedStandardContains(search) || app.metadata.bundleIdentifier.localizedStandardContains(search)
    }
}

private struct LibraryRow: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp
    @Binding var installs: SigningRecord?
    @State private var asksRemoval = false

    var body: some View {
        NavigationLink(value: app.id) {
            AppRow(icon: model.library.icon(for: app), title: app.metadata.name) {
                Text(app.metadata.versionText)
                Text(state)
            }
            .zoomSource(app.id)
        }
        .contextMenu {
            if model.library.ipa(for: app) != nil {
                Button(app.history.isEmpty ? "Sign" : "Sign again", systemImage: "signature") { model.startSigning(app) }.disabled(app.isEncrypted)
            }
            if let record = model.installable(app) {
                Button(app.installation == nil ? "Install" : "Install again", systemImage: "square.and.arrow.down") { installs = record }
            }
            Button("Remove from library", systemImage: "trash", role: .destructive) { asksRemoval = true }
        }
        .swipeActions { InstalledButton(app: app).tint(.ray) }
        .confirmsRemoval(of: app, isPresented: $asksRemoval)
    }

    private var state: String {
        if model.library.ipa(for: app) == nil, model.installable(app) == nil { return "Record only" }
        guard let last = app.history.first(where: { $0.signedApp != nil }) else { return "Not signed yet" }
        return "\(last.isSigned ? "Signed" : "Modified") \(last.date.formatted(.relative(presentation: .named)))"
    }
}

/// Moves an app between the two categories, because only the user knows what is on the device.
struct InstalledButton: View {
    @Environment(AppModel.self) private var model
    let app: LibraryApp

    var body: some View {
        let isInstalled = app.installation != nil
        Button(isInstalled ? "Mark as not installed" : "Mark as installed", systemImage: isInstalled ? "minus.circle" : "checkmark.circle") {
            let identifier = app.history.lazy.compactMap(\.signedApp).first?.metadata.bundleIdentifier ?? app.metadata.bundleIdentifier
            do { try model.library.setInstalled(app.id, as: isInstalled ? nil : identifier) } catch { model.report("The app couldn't be moved", error) }
        }
    }
}
