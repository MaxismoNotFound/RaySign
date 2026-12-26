import RaySignKit
import SwiftUI

struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.sourcesPath) {
            Group {
                if model.sources.sources.isEmpty {
                    ContentUnavailableView {
                        Label("No sources", systemImage: "square.stack.3d.up")
                    } description: {
                        Text("Add the address of an AltStore source to browse its apps and see newer versions.")
                    } actions: {
                        Button("Add source") { model.pendingSource = PendingSource(text: "") }.primaryActionStyle()
                    }
                } else {
                    list
                }
            }
            .navigationTitle("Sources")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add source", systemImage: "plus") { model.pendingSource = PendingSource(text: "") }
                }
            }
            .navigationDestination(for: SourceRoute.self) { route in
                switch route {
                case .source(let url): SourceDetailView(url: url)
                case .app(let source, let id): SourceAppView(source: source, id: id)
                }
            }
        }
    }

    private var list: some View {
        List {
            if search.isEmpty {
                Section {
                    ForEach(model.sources.sources) { SourceRow(source: $0) }
                } footer: {
                    if let date = model.sources.lastRefresh { Text("Last refreshed \(date, format: .relative(presentation: .named))") }
                }
            } else {
                SearchResults(search: search)
            }
        }
        .searchable(text: $search, prompt: "Search all sources")
        .refreshable { await model.sources.refreshAll() }
    }
}

private struct SourceRow: View {
    @Environment(AppModel.self) private var model
    let source: SourceRecord

    var body: some View {
        NavigationLink(value: SourceRoute.source(source.url)) {
            HStack {
                AppRow(icon: model.sources.catalogs[source.url]?.iconURL, title: source.name) {
                    if let problem = source.problem {
                        Text(problem).foregroundStyle(.red).lineLimit(3)
                    } else {
                        Text("Apps: \(model.sources.catalogs[source.url]?.apps.count ?? 0)")
                    }
                }
                if model.sources.refreshing.contains(source.url) { Spacer(); ProgressView() }
            }
        }
        .contextMenu {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.sources.refresh(source.url) } }
            ShareLink(item: source.url)
            Button("Remove", systemImage: "trash", role: .destructive) { remove() }
        }
        .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { remove() } }
    }

    private func remove() {
        do { try model.sources.remove(source.url) } catch { model.report("The source couldn't be removed", error) }
    }
}

private struct SearchResults: View {
    @Environment(AppModel.self) private var model
    let search: String

    var body: some View {
        let matches = model.sources.sources.flatMap { source in
            (model.sources.catalogs[source.url]?.apps ?? []).filter { $0.matches(search) }.map { SearchMatch(source: source, app: $0) }
        }
        if matches.isEmpty { ContentUnavailableView.search(text: search) }
        ForEach(matches) { SourceAppRow(app: $0.app, source: $0.source, showsSource: true) }
    }
}

private struct SearchMatch: Identifiable {
    let source: SourceRecord
    let app: SourceApp
    var id: SourceRoute { .app(source: source.url, id: app.id) }
}

struct SourceAppRow: View {
    let app: SourceApp
    let source: SourceRecord
    var showsSource = false

    var body: some View {
        NavigationLink(value: SourceRoute.app(source: source.url, id: app.id)) {
            AppRow(icon: app.iconURL, title: app.name) {
                Text(app.subtitle ?? app.developer ?? app.bundleIdentifier).lineLimit(2)
                if showsSource { Text(source.name) }
            }
        }
    }
}

extension SourceApp {
    func matches(_ search: String) -> Bool {
        search.isEmpty || [name, developer, subtitle, bundleIdentifier].contains { $0?.localizedStandardContains(search) == true }
    }
}
