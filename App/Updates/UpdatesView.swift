import RaySignKit
import SwiftUI

/// Information only: nothing here downloads, signs or installs by itself.
struct UpdatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let report = model.updates
        NavigationStack(path: $model.updatesPath) {
            List {
                if report.updates.isEmpty { empty }
                Group {
                    if !report.updates.isEmpty {
                        Section { ForEach(report.updates) { UpdateRow(update: $0) } }
                    }
                    if !report.incomparable.isEmpty {
                        Section {
                            ForEach(report.incomparable) { item in
                                AppRow(icon: model.library.icon(for: item.app), title: item.app.metadata.name) {
                                    Text("Recorded: \(item.recordedVersion ?? "no version") · Listed: \(item.sourceVersion ?? "no version")")
                                    Text(item.sourceName)
                                }
                            }
                        } header: { Text("Can't be compared") } footer: { Text("One of the versions isn't a version number, so RaySign doesn't guess which is newer.") }
                    }
                    status
                }
                .blurredRows()
            }
            .blurredScreen()
            .refreshable { await model.sources.refreshAll() }
            .animates(report.updates.map(\.id))
            .navigationTitle("Updates")
            .navigationDestination(for: String.self) { UpdateDetailView(id: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if model.sources.isRefreshing { ProgressView() } else {
                        Button("Refresh sources", systemImage: "arrow.clockwise") { Task { await model.sources.refreshAll() } }
                            .disabled(model.sources.sources.isEmpty)
                    }
                }
            }
        }
    }

    private var empty: some View {
        Section {
            if model.sources.sources.isEmpty {
                ContentUnavailableView {
                    Label("No sources to compare with", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Add a source to see newer versions of the apps in your library.")
                } actions: {
                    Button("Add source") { model.pendingSource = PendingSource(text: "") }.primaryActionStyle()
                }
            } else if model.library.apps.isEmpty {
                ContentUnavailableView("Your library is empty", systemImage: "books.vertical", description: Text("Import or download an app, and newer versions of it appear here."))
            } else {
                ContentUnavailableView("No newer versions", systemImage: "checkmark.circle", description: Text("Your sources list nothing newer than the versions in your library."))
            }
        }
        .listRowBackground(Color.clear)
    }

    private var status: some View {
        Section {
            LabeledContent("Last successful refresh") {
                if let date = model.sources.lastRefresh { Text(date, format: .dateTime.day().month().hour().minute()) } else { Text("Never") }
            }
            ForEach(model.sources.sources.filter { $0.problem != nil }) { source in
                Label("\(source.name): \(source.problem ?? "")", systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red)
            }
        } footer: {
            Text("RaySign compares the versions recorded in your library with the versions your sources publish. iOS doesn't let apps see what is installed, so this may differ from the apps on your device. Nothing is updated automatically.")
        }
    }
}

struct UpdateRow: View {
    @Environment(AppModel.self) private var model
    let update: AvailableUpdate

    var body: some View {
        NavigationLink(value: update.id) {
            AppRow(icon: model.library.icon(for: update.app) ?? update.sourceApp.iconURL, title: update.app.metadata.name) {
                VersionChange(update: update)
                Text(update.sourceName)
            }
        }
        .accessibilityIdentifier("update-row")
    }
}

private struct VersionChange: View {
    let update: AvailableUpdate

    var body: some View {
        HStack(spacing: Space.tiny) {
            Text(text(update.recordedVersion, update.app.metadata.build))
            Image(systemName: "arrow.right").font(.caption.weight(.bold))
            Text(text(update.version.version, update.version.build)).foregroundStyle(.tint).fontWeight(.semibold)
        }
        .accessibilityElement()
        .accessibilityLabel("Version \(update.recordedVersion) recorded, \(update.version.version) available")
    }

    /// Builds only matter when the version itself is the same.
    private func text(_ version: String, _ build: String?) -> String {
        guard update.recordedVersion == update.version.version, let build else { return version }
        return "\(version) (\(build))"
    }
}

struct UpdateDetailView: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        if let update = model.updates.updates.first(where: { $0.id == id }) {
            List {
                Group {
                    Section {
                        AppRow(icon: model.library.icon(for: update.app) ?? update.sourceApp.iconURL, title: update.app.metadata.name) { VersionChange(update: update) }
                    }
                    Section("Recorded in your library") {
                        LabeledContent("Version", value: update.app.metadata.versionText)
                        LabeledContent("Imported") { Text(update.app.importedAt, style: .date) }
                        NavigationLink("Open in library") { LibraryAppView(id: update.app.id) }
                    }
                    Section("Available") {
                        LabeledContent("Version", value: update.version.version)
                        if let build = update.version.build { LabeledContent("Build", value: build) }
                        if let date = update.version.date { LabeledContent("Released") { Text(date, style: .date) } }
                        if let size = update.version.size { LabeledContent("Size", value: size.fileSize) }
                        LabeledContent("Source", value: update.sourceName)
                        if !update.otherSources.isEmpty { LabeledContent("Also newer in", value: update.otherSources.formatted()) }
                        Button("Show in source", systemImage: "square.stack.3d.up") { model.showInSearch(source: update.sourceURL, app: update.sourceApp.id) }
                    }
                    Section("Release notes") {
                        if let notes = update.version.notes { Text(notes).textSelection(.enabled) } else {
                            Text("The source gives no release notes for this version.").foregroundStyle(.secondary)
                        }
                    }
                }
                .blurredRows()
            }
            .blurredScreen()
            .navigationTitle(update.app.metadata.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("No newer version", systemImage: "checkmark.circle", description: Text("Your library now has the latest version your sources list."))
        }
    }
}
