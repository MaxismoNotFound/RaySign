import RaySignKit
import SwiftUI

/// The list of sources in Settings. Their apps are on Home and in Search.
struct SourcesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.sources.sources.isEmpty { NoSourcesView() } else {
                List {
                    Group {
                        Section {
                            ForEach(model.sources.sources) { SourceRow(source: $0) }
                        } footer: {
                            if let date = model.sources.lastRefresh { Text("Last refreshed \(date, format: .relative(presentation: .named))") }
                        }
                    }
                    .blurredRows()
                }
                .refreshable { await model.sources.refreshAll() }
                .animates(model.sources.sources.map(\.url))
            }
        }
        .blurredScreen()
        .navigationTitle("Sources")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add source", systemImage: "plus") { model.pendingSource = PendingSource(text: "") }
            }
        }
    }
}

struct NoSourcesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("No sources", systemImage: "square.stack.3d.up").bouncesOnAppear()
        } description: {
            Text("Add the address of an AltStore source to discover its apps and see newer versions.")
        } actions: {
            Button("Add source") { model.pendingSource = PendingSource(text: "") }.primaryActionStyle()
        }
    }
}

extension View {
    /// Lets a navigation stack open sources and their apps.
    func sourceDestinations() -> some View {
        navigationDestination(for: SourceRoute.self) { route in
            switch route {
            case .list: SourcesView()
            case .source(let url): SourceDetailView(url: url).zooms(from: route)
            case .app(let source, let id, _): SourceAppView(source: source, id: id).zooms(from: route)
            }
        }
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
            .zoomSource(SourceRoute.source(source.url))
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

struct SourceAppRow: View {
    @AppStorage(Preference.showsDescriptions) private var showsDescriptions = false
    let app: SourceApp
    let source: SourceRecord
    var place = ""

    var body: some View {
        let route = SourceRoute.app(source: source.url, id: app.id, place: place)
        NavigationLink(value: route) {
            AppRow(icon: app.iconURL, title: app.name) {
                Text(app.tagline).lineLimit(2)
                if showsDescriptions, let summary = app.summary { Text(summary).font(.footnote).lineLimit(3) }
            }
            .zoomSource(route)
        }
    }
}

extension ListedApp {
    var route: SourceRoute { .app(source: source.url, id: app.id) }
}

extension SourceApp {
    var tagline: String { subtitle ?? developer ?? bundleIdentifier }

    func matches(_ search: String) -> Bool {
        search.isEmpty || [name, developer, subtitle, bundleIdentifier].contains { $0?.localizedStandardContains(search) == true }
    }
}
