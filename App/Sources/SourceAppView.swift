import RaySignKit
import SwiftUI

/// An app of a source, laid out like its page in the App Store would be.
struct SourceAppView: View {
    @Environment(AppModel.self) private var model
    let source: URL
    let id: String

    var body: some View {
        if let record = model.sources.sources.first(where: { $0.url == source }),
           let app = model.sources.catalogs[source]?.apps.first(where: { $0.id == id }) {
            let latest = app.latest(for: AppModel.osVersion), listing = model.appStore[app.bundleIdentifier]
            // The App Store's are more complete than those of most sources.
            let screenshots = listing.map(\.screenshots).flatMap { $0.isEmpty ? nil : $0 } ?? app.screenshots
            ScrollView {
                VStack(alignment: .leading, spacing: Space.large) {
                    if let banner = listing?.banner { AppStoreBanner(url: banner).clipShape(.rect(cornerRadius: 24)).padding(.horizontal, Space.large) }
                    header(app, record, latest)
                    Highlights(app: app, version: latest, listing: listing)
                    whatsNew(app, record, latest)
                    if !screenshots.isEmpty { Screenshots(urls: screenshots) }
                    if let summary = app.summary { PageSection("Description") { ExpandableText(text: summary) } }
                    if let listing { PageSection("App Store") { AppStoreFacts(listing: listing) } }
                    information(app, record, latest)
                    permissions(app)
                }
                .padding(.vertical, Space.large)
            }
            .blurredScreen()
            .animates(listing)
            .task { model.appStore.load(app.bundleIdentifier) }
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("No longer listed", systemImage: "app.dashed", description: Text("The source was removed or no longer offers this app."))
        }
    }

    private func header(_ app: SourceApp, _ source: SourceRecord, _ latest: SourceVersion?) -> some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            AppHeader(icon: app.iconURL, title: app.name, subtitle: app.tagline) {
                GetButton(listed: ListedApp(source: source, app: app))
            }
            if let problem = problem(app, latest) { Text(problem).font(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, Space.large)
    }

    private func problem(_ app: SourceApp, _ latest: SourceVersion?) -> String? {
        if app.versions.isEmpty { return "This source lists no versions." }
        guard let latest else { return "None of the listed versions run on this version of iOS." }
        return latest.downloadURL == nil ? "This source doesn't offer a direct download for this version." : nil
    }

    @ViewBuilder private func whatsNew(_ app: SourceApp, _ source: SourceRecord, _ latest: SourceVersion?) -> some View {
        if !app.versions.isEmpty {
            PageSection("What's New") {
                if let latest {
                    HStack {
                        Text("Version \(latest.version)")
                        Spacer()
                        if let date = latest.date { Text(date, format: .relative(presentation: .named)) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    if let notes = latest.notes { ExpandableText(text: notes) }
                }
                if app.versions.count > 1 {
                    NavigationLink("Version History") {
                        List(Array(app.versions.enumerated()), id: \.offset) { _, version in
                            Section {
                                VersionFacts(version: version)
                                DownloadButton(app: app, version: version, source: source)
                            }
                            .blurredRows()
                        }
                        .blurredScreen()
                        .navigationTitle("Version History")
                    }
                }
            }
        }
    }

    private func information(_ app: SourceApp, _ source: SourceRecord, _ latest: SourceVersion?) -> some View {
        let facts: [(label: String, value: String?)] = [
            ("Source", source.name), ("Developer", app.developer), ("Size", latest?.size?.fileSize), ("Category", app.category?.capitalized),
            ("Compatibility", latest?.minimumOSVersion.map { "iOS \($0) or later" }), ("Bundle identifier", app.bundleIdentifier)
        ]
        return PageSection("Information") {
            ForEach(facts.filter { $0.value != nil }, id: \.label) { fact in
                HStack(alignment: .firstTextBaseline, spacing: Space.large) {
                    Text(fact.label).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(fact.value ?? "").multilineTextAlignment(.trailing).textSelection(.enabled)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                Divider()
            }
        }
    }

    @ViewBuilder private func permissions(_ app: SourceApp) -> some View {
        if !app.entitlements.isEmpty || !app.privacy.isEmpty {
            PageSection("Permissions") {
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

private struct PageTitle: View {
    let title: LocalizedStringKey

    var body: some View { Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader) }
}

private struct PageSection<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            PageTitle(title: title)
            content
        }
        .blurredCard()
        .padding(.horizontal, Space.large)
        .entrance(1)
    }
}

/// The strip of short facts below the header.
private struct Highlights: View {
    let app: SourceApp
    let version: SourceVersion?
    let listing: AppStoreListing?

    var body: some View {
        let facts: [(label: String, value: String?)] = [
            ("Version", version?.version), ("Rating", listing?.ratingText), ("Size", version?.size?.fileSize), ("Requires", version?.minimumOSVersion.map { "iOS \($0)" }),
            ("Category", app.category?.capitalized), ("Updated", version?.date?.formatted(date: .abbreviated, time: .omitted))
        ]
        let known = facts.filter { $0.value != nil }
        if !known.isEmpty {
            VStack(spacing: Space.medium) {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.large) {
                        ForEach(known, id: \.label) { fact in
                            if fact.label != known.first?.label { Divider().frame(height: 32) }
                            VStack(spacing: Space.tiny) {
                                Text(fact.label).font(.caption.weight(.medium)).textCase(.uppercase)
                                Text(fact.value ?? "").font(.system(.title3, design: .rounded).weight(.semibold))
                            }
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 72)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .contentMargins(Space.large, for: .scrollContent)
            }
            .background { Frost() }
            .clipShape(.rect(cornerRadius: 24))
            .padding(.horizontal, Space.large)
        }
    }
}

/// Shows the start of a long text until the user asks for the rest.
struct ExpandableText: View {
    let text: String
    @State private var isExpanded = false

    var body: some View {
        // shortcut: guesses from the length whether four lines are enough; measure the text if "more" appears without need.
        let isCut = !isExpanded && (text.count > 200 || text.filter(\.isNewline).count > 3)
        VStack(alignment: .leading, spacing: Space.tiny) {
            Text(text).lineLimit(isCut ? 4 : nil).textSelection(.enabled)
            if isCut { Button("more") { isExpanded = true } }
        }
        .animates(isExpanded)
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

struct Screenshots: View {
    let urls: [URL]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            PageTitle(title: "Preview").padding(.horizontal, Space.large)
            ScrollView(.horizontal) {
                LazyHStack(spacing: Space.medium) {
                    ForEach(urls, id: \.self) { url in
                        RemoteImage(url: url, box: CGSize(width: 0, height: 430), mode: .fit) { Rectangle().fill(.quaternary).frame(width: 200) }
                            .clipShape(.rect(cornerRadius: 20))
                            .recedesAtEdges()
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, Space.large, for: .scrollContent)
            .frame(height: 430)
            .accessibilityLabel("Screenshots")
        }
    }
}
