import RaySignKit
import SwiftUI

struct SourceDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var search = ""
    /// Nil until the first search is done.
    @State private var matches: [SourceApp]?

    private struct Query: Equatable {
        let search: String
        let revision: Int
    }

    var body: some View {
        if let source = model.sources.sources.first(where: { $0.url == url }) {
            let catalog = model.sources.catalogs[url]
            List {
                Group {
                    if search.isEmpty { about(source, catalog) }
                    if let catalog {
                        let apps = search.isEmpty ? catalog.apps : matches ?? []
                        let featured = search.isEmpty ? catalog.featured.compactMap { id in catalog.apps.first { $0.id == id } } : []
                        if !featured.isEmpty {
                            Section("Featured") { ForEach(featured) { SourceAppRow(app: $0, source: source, place: "featured") } }
                        }
                        Section("Apps") {
                            if apps.isEmpty, search.isEmpty || matches != nil { Text(search.isEmpty ? "This source lists no apps." : "No matching apps.").foregroundStyle(.secondary) }
                            ForEach(apps) { SourceAppRow(app: $0, source: source) }
                        }
                        if search.isEmpty { news(catalog, source); issues(catalog) }
                    }
                }
                .blurredRows()
            }
            .blurredScreen()
            .searchable(text: $search)
            .task(id: Query(search: search, revision: model.sources.revision)) {
                let found = search.isEmpty ? nil : await Self.apps(matching: search, in: catalog?.apps ?? [])
                if !Task.isCancelled { matches = found }
            }
            .refreshable { await model.sources.refresh(url) }
            .navigationTitle(source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Source actions", systemImage: "ellipsis") {
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.sources.refresh(url) } }
                        ShareLink(item: url)
                        if let website = catalog?.website { Link(destination: website) { Label("Open website", systemImage: "safari") } }
                        Button("Remove source", systemImage: "trash", role: .destructive) {
                            do { try model.sources.remove(url); dismiss() } catch { model.report("The source couldn't be removed", error) }
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView("This source was removed", systemImage: "square.stack.3d.up.slash")
        }
    }

    /// Runs off the main actor, because a source can list thousands of apps.
    private nonisolated static func apps(matching search: String, in apps: [SourceApp]) async -> [SourceApp] {
        apps.filter { $0.matches(search) }
    }

    private func about(_ source: SourceRecord, _ catalog: SourceCatalog?) -> some View {
        Section {
            if let text = catalog?.summary ?? catalog?.subtitle { Text(text) }
            Fact("Address", source.url.absoluteString)
            if let date = source.refreshedAt { LabeledContent("Last refreshed") { Text(date, format: .relative(presentation: .named)) } }
            if let problem = source.problem {
                Label("\(problem) Showing the last saved version.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private func news(_ catalog: SourceCatalog, _ source: SourceRecord) -> some View {
        if !catalog.news.isEmpty {
            Section("News") {
                ForEach(catalog.news.prefix(20)) { item in
                    VStack(alignment: .leading, spacing: Space.tiny) {
                        Text(item.title).font(.headline)
                        if let caption = item.caption { Text(caption).font(.subheadline).foregroundStyle(.secondary) }
                        if let date = item.date { Text(date, style: .date).font(.caption).foregroundStyle(.secondary) }
                        if let link = item.url { Link(link.host ?? "Open link", destination: link).font(.subheadline) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func issues(_ catalog: SourceCatalog) -> some View {
        if !catalog.issues.isEmpty {
            Section {
                DisclosureGroup("Problems in this source (\(catalog.issues.count))") {
                    ForEach(catalog.issues.prefix(50), id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
    }
}
