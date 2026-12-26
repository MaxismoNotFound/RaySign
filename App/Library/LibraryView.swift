import RaySignKit
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.library.apps.isEmpty {
                    ContentUnavailableView("Your library is empty", systemImage: "books.vertical",
                                           description: Text("Import an IPA on the Sign tab, or download one from a source."))
                } else {
                    List {
                        Section {
                            ForEach(model.library.apps.filter(matches)) { app in
                                NavigationLink(value: app.id) {
                                    AppRow(icon: model.library.icon(for: app), title: app.metadata.name) {
                                        Text(app.metadata.versionText)
                                        Text(state(app))
                                    }
                                }
                            }
                        } footer: { Text("IPA files use \(model.library.storageUsed.fileSize).") }
                    }
                    .searchable(text: $search)
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: UUID.self) { LibraryAppView(id: $0) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .noticeAlert()
    }

    private func matches(_ app: LibraryApp) -> Bool {
        search.isEmpty || app.metadata.name.localizedStandardContains(search) || app.metadata.bundleIdentifier.localizedStandardContains(search)
    }

    private func state(_ app: LibraryApp) -> String {
        if model.library.ipa(for: app) == nil { return "Record only" }
        guard let last = app.history.first(where: { $0.signedApp != nil }) else { return "Not signed yet" }
        return "Signed \(last.date.formatted(.relative(presentation: .named)))"
    }
}
