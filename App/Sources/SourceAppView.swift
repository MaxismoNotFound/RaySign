import RaySignKit
import SwiftUI

struct SourceAppView: View {
    @Environment(AppModel.self) private var model
    let source: URL
    let id: String

    var body: some View {
        if let record = model.sources.sources.first(where: { $0.url == source }),
           let app = model.sources.catalogs[source]?.apps.first(where: { $0.id == id }) {
            List {
                header(app)
                latest(app, record)
                if !app.screenshots.isEmpty { Screenshots(urls: app.screenshots) }
                if let summary = app.summary { Section("Description") { Text(summary).textSelection(.enabled) } }
                versions(app, record)
                Section("Information") {
                    Fact("Bundle identifier", app.bundleIdentifier)
                    Fact("Developer", app.developer)
                    if let category = app.category { Fact("Category", category.capitalized) }
                    Fact("Source", record.name)
                }
                permissions(app)
            }
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("No longer listed", systemImage: "app.dashed", description: Text("The source was removed or no longer offers this app."))
        }
    }

    private func header(_ app: SourceApp) -> some View {
        Section {
            HStack(spacing: Space.large) {
                AppIcon(url: app.iconURL, size: 84)
                VStack(alignment: .leading, spacing: Space.tiny) {
                    Text(app.name).font(.title2.weight(.semibold))
                    if let subtitle = app.subtitle ?? app.developer { Text(subtitle).foregroundStyle(.secondary) }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder private func latest(_ app: SourceApp, _ source: SourceRecord) -> some View {
        Section("Latest version") {
            if let version = app.latest(for: AppModel.osVersion) {
                VersionFacts(version: version)
                DownloadButton(app: app, version: version, source: source)
            } else {
                Text(app.versions.isEmpty ? "This source lists no versions." : "None of the listed versions run on this version of iOS.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func versions(_ app: SourceApp, _ source: SourceRecord) -> some View {
        if app.versions.count > 1 {
            Section {
                NavigationLink {
                    List(Array(app.versions.enumerated()), id: \.offset) { _, version in
                        Section {
                            VersionFacts(version: version)
                            DownloadButton(app: app, version: version, source: source)
                        }
                    }
                    .navigationTitle("Versions")
                } label: { LabeledContent("All versions", value: app.versions.count.formatted()) }
            }
        }
    }

    @ViewBuilder private func permissions(_ app: SourceApp) -> some View {
        if !app.entitlements.isEmpty || !app.privacy.isEmpty {
            Section("Permissions") {
                ForEach(app.privacy.keys.sorted(), id: \.self) { key in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(key).font(.subheadline.weight(.medium))
                        Text(app.privacy[key] ?? "").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ForEach(app.entitlements, id: \.self) { Text($0).font(.footnote.monospaced()) }
            }
        }
    }
}

struct VersionFacts: View {
    let version: SourceVersion

    var body: some View {
        LabeledContent("Version", value: [version.version, version.build.map { "(\($0))" }].compactMap { $0 }.joined(separator: " "))
        if let date = version.date { LabeledContent("Released") { Text(date, style: .date) } }
        if let size = version.size { LabeledContent("Size", value: size.fileSize) }
        if let minimum = version.minimumOSVersion { LabeledContent("Requires iOS", value: minimum) }
        if let notes = version.notes { Text(notes).textSelection(.enabled) }
    }
}

private struct Screenshots: View {
    let urls: [URL]

    var body: some View {
        Section {
            ScrollView(.horizontal) {
                LazyHStack(spacing: Space.medium) {
                    ForEach(urls, id: \.self) { url in
                        AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: {
                            RoundedRectangle(cornerRadius: 16).fill(.quaternary).frame(width: 150)
                        }
                        .clipShape(.rect(cornerRadius: 16))
                    }
                }
                .padding(.horizontal, Space.large)
            }
            .scrollIndicators(.hidden)
            .frame(height: 320)
            .listRowInsets(EdgeInsets())
            .accessibilityLabel("Screenshots")
        }
        .listRowBackground(Color.clear)
    }
}
