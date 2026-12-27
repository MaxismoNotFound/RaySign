import RaySignKit
import SwiftUI

/// Laid out like the updates in the App Store. Nothing here downloads, signs or installs until the user taps a button.
struct UpdatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let report = model.updates
        // Without the file there is nothing to sign.
        let downloaded = report.downloaded.filter { model.library.ipa(for: $0) != nil }
        NavigationStack {
            List {
                if let update = model.selfUpdater.update { SelfUpdateSection(listed: update).blurredRows() }
                if report.updates.isEmpty, downloaded.isEmpty { empty }
                Group {
                    if !report.updates.isEmpty {
                        Section("Available") {
                            ForEach(report.updates) { update in
                                let notes = update.version.notes
                                UpdateRow(update: update).listRowSeparator(notes == nil ? .automatic : .hidden, edges: .bottom)
                                if let notes { ExpandableText(text: notes).font(.subheadline) }
                            }
                        }
                    }
                    if !downloaded.isEmpty {
                        Section {
                            ForEach(downloaded) { app in
                                HStack(spacing: Space.medium) {
                                    AppRow(icon: model.library.icon(for: app), title: app.metadata.name) { Text(app.metadata.versionText) }
                                    Spacer(minLength: 0)
                                    Button("Sign") { model.signUpdate(app) }
                                        .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.bold))
                                        .disabled(app.isEncrypted)
                                        .accessibilityLabel("Sign \(app.metadata.name)")
                                }
                            }
                        } header: { Text("Ready to sign") } footer: { Text("These updates are downloaded. Sign them with the choices you made for the version before.") }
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
            .refreshable { await model.checkForUpdates() }
            .animates(report.updates.map(\.id) + downloaded.map(\.id.uuidString))
            .navigationTitle("Updates")
            .sourceDestinations()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if model.sources.isRefreshing || model.selfUpdater.isChecking { ProgressView() } else {
                        Button("Check for updates", systemImage: "arrow.clockwise") { Task { await model.checkForUpdates() } }
                    }
                }
            }
        }
        .zoomScope()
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

/// A newer RaySign. Its button downloads it, and then opens the signing screen.
struct SelfUpdateSection: View {
    let listed: ListedApp

    var body: some View {
        if let version = listed.app.latest(for: AppModel.osVersion) {
            Section {
                HStack(spacing: Space.medium) {
                    AppRow(icon: listed.app.iconURL, title: "RaySign \(version.version)") { Text("You have \(AppModel.version)") }
                    Spacer(minLength: 0)
                    GetButton(listed: listed).buttonStyle(.bordered)
                }
                if let notes = version.notes { ExpandableText(text: notes) }
            } header: { Text("New version of RaySign") } footer: {
                Text("Sign it with the certificate this RaySign was signed with, so that iOS replaces it and keeps your data. You can also update it in the app you installed RaySign with.")
            }
        }
    }
}

struct UpdateRow: View {
    @Environment(AppModel.self) private var model
    let update: AvailableUpdate

    var body: some View {
        let route = SourceRoute.app(source: update.offer.source.url, id: update.id, place: "updates")
        NavigationLink(value: route) {
            HStack(spacing: Space.medium) {
                AppRow(icon: model.library.icon(for: update.app) ?? update.offer.app.iconURL, title: update.app.metadata.name) {
                    VersionChange(update: update)
                    Text(update.offer.source.name).lineLimit(1)
                    if update.version.downloadURL == nil { Text("No direct download") }
                }
                Spacer(minLength: 0)
                UpdateButton(listed: update.offer, version: update.version).buttonStyle(.bordered)
            }
            .zoomSource(route)
        }
        .navigationLinkIndicatorVisibility(.hidden)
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
