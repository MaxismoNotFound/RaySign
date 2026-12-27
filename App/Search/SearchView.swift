import RaySignKit
import SwiftUI

/// Searches the apps of every source. An app that several offer appears once, and its page has the others.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var seed = Int.random(in: 0 ... .max)
    /// Nil until the first search is done.
    @State private var matches: [ListedApp]?

    private struct Query: Equatable {
        let text: String
        let revision: Int
    }

    var body: some View {
        let text = search.trimmingCharacters(in: .whitespaces)
        NavigationStack {
            Group {
                if model.sources.sources.isEmpty { NoSourcesView() } else {
                    List {
                        Group {
                            if text.isEmpty {
                                // A row and not a header, which would get a background of its own while scrolling.
                                Text("Suggested").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader).listRowSeparator(.hidden)
                                Suggestions(seed: seed)
                            } else if let matches {
                                if matches.isEmpty { ContentUnavailableView.search(text: text).listRowSeparator(.hidden) }
                                ForEach(matches) { SearchRow(listed: $0) }
                            }
                        }
                        // The rows fill the screen, so a surface of their own would end in a hard edge above the first one.
                        .listRowBackground(Color.clear)
                    }
                    .animates(text.isEmpty)
                    .listStyle(.plain)
                    .task(id: Query(text: text, revision: model.sources.revision)) {
                        let found = text.isEmpty ? nil : await Self.apps(matching: text, in: model.sources.listedApps, osVersion: AppModel.osVersion)
                        if !Task.isCancelled { matches = found }
                    }
                }
            }
            .blurredScreen()
            .navigationTitle("Search")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Apps and developers")
            .autocorrectionDisabled()
            .sourceDestinations()
        }
        .zoomScope()
    }

    /// Runs off the main actor, because sources can list thousands of apps.
    private nonisolated static func apps(matching text: String, in listed: [ListedApp], osVersion: AppVersion) async -> [ListedApp] {
        // The source it comes from may describe it in other words than the one that matches.
        let found = Set(listed.filter { $0.app.matches(text) }.map(\.app.bundleIdentifier))
        return listed.filter { found.contains($0.app.bundleIdentifier) }.onePerApp(for: osVersion)
    }
}

/// On its own, so that typing and opening an app don't pick the apps again.
private struct Suggestions: View {
    @Environment(AppModel.self) private var model
    let seed: Int

    var body: some View {
        ForEach(model.sources.discover(12, seed: seed, osVersion: AppModel.osVersion)) { SearchRow(listed: $0) }
    }
}

private struct SearchRow: View {
    @Environment(AppModel.self) private var model
    let listed: ListedApp

    var body: some View {
        let screenshots = model.appStore.screenshots(of: listed.app)
        NavigationLink(value: listed.route) {
            VStack(alignment: .leading, spacing: Space.medium) {
                HStack(spacing: Space.small) {
                    AppRow(icon: listed.app.iconURL, title: listed.app.name) {
                        Text(listed.app.tagline).lineLimit(1)
                        Text(listed.source.name).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    GetButton(listed: listed).buttonStyle(.bordered)
                }
                if !screenshots.isEmpty {
                    ScreenshotStrip(urls: screenshots).frame(height: 190)
                }
            }
            .padding(.vertical, Space.small)
            .zoomSource(listed.route)
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .animates(screenshots)
        .task {
            // Apple refuses too many requests, so rows that only pass by while scrolling or typing don't ask.
            guard listed.app.screenshots.isEmpty, (try? await Task.sleep(for: .seconds(0.5))) != nil else { return }
            model.appStore.load(listed.app.bundleIdentifier)
        }
    }
}
