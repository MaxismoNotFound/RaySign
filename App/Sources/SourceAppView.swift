import RaySignKit
import SwiftUI

/// An app of a source, laid out like its page in the App Store would be.
struct SourceAppView: View {
    @Environment(AppModel.self) private var model
    let source: URL
    let id: String
    @State private var chosen: (source: URL, version: SourceVersion)?

    var body: some View {
        let offers = model.sources.offers(of: id)
        // What was chosen may be gone after a refresh.
        if let listed = offers.first(where: { $0.source.url == chosen?.source }) ?? offers.first(where: { $0.source.url == source }) {
            let app = listed.app, record = listed.source
            let latest = app.versions.first { $0 == chosen?.version } ?? app.latest(for: AppModel.osVersion), listing = model.appStore[app.bundleIdentifier]
            // The App Store's are more complete than those of most sources.
            let screenshots = listing.map(\.screenshots).flatMap { $0.isEmpty ? nil : $0 } ?? app.screenshots
            ScrollView {
                VStack(alignment: .leading, spacing: Space.large) {
                    if let banner = listing?.banner { AppStoreHero(url: banner) }
                    header(listed, offers, latest)
                    Highlights(app: app, version: latest, listing: listing)
                    whatsNew(app, record, latest)
                    if !screenshots.isEmpty { Screenshots(urls: screenshots) }
                    if let summary = app.summary { PageSection("Description") { ExpandableText(text: summary) } }
                    if let listing { PageSection("App Store") { AppStoreFacts(listing: listing) } }
                    information(app, record, latest)
                    permissions(app)
                }
                .padding(.top, listing?.banner == nil ? Space.large : 0)
                .padding(.bottom, Space.large)
            }
            .ignoresSafeArea(edges: listing?.banner == nil ? [] : .top)
            .blurredScreen()
            .animates(listing)
            .task { model.appStore.load(app.bundleIdentifier) }
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
            // The title would cover the banner, and the name is right below it.
            .toolbar { if listing?.banner != nil { ToolbarItem(placement: .principal) { Text(verbatim: "") } } }
        } else {
            ContentUnavailableView("No longer listed", systemImage: "app.dashed", description: Text("The source was removed or no longer offers this app."))
        }
    }

    private func header(_ listed: ListedApp, _ offers: [ListedApp], _ latest: SourceVersion?) -> some View {
        let app = listed.app
        return VStack(alignment: .leading, spacing: Space.medium) {
            AppHeader(icon: app.iconURL, title: app.name, subtitle: app.tagline) {
                OfferButton(listed: listed, version: latest)
            }
            OfferMenu(offers: offers, listed: listed, version: latest) { chosen = ($0, $1) }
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
        let recorded = model.library.apps.first { $0.metadata.bundleIdentifier == id }
        let facts: [(label: String, value: String?)] = [
            ("In your library", recorded?.metadata.versionText), ("Source", source.name), ("Developer", app.developer), ("Size", latest?.size?.fileSize), ("Category", app.category?.capitalized),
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

/// Chooses the source and the version that the page offers, and the source of the app's updates. On every app's page,
/// also when there is only one choice.
struct OfferMenu: View {
    @Environment(AppModel.self) private var model
    let offers: [ListedApp]
    let listed: ListedApp
    let version: SourceVersion?
    let choose: (URL, SourceVersion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            menu
            if offers.count > 1, let preferred = offers.first(where: { $0.source.isPreferred(for: listed.app.bundleIdentifier) }) {
                Label("Updates come only from \(preferred.source.name).", systemImage: "star.fill").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var menu: some View {
        let current = [listed.source.name, version?.version].compactMap { $0 }.joined(separator: " · ")
        return Menu {
            ForEach(offers) { offer in
                Menu {
                    ForEach(Array(offer.app.versions.enumerated()), id: \.offset) { _, offered in
                        Button { choose(offer.source.url, offered) } label: {
                            if offer.id == listed.id, offered == version { Label(offered.version, systemImage: "checkmark") } else { Text(offered.version) }
                        }
                        .disabled(!offered.supports(osVersion: AppModel.osVersion))
                    }
                } label: {
                    Text(offer.source.name)
                    Text(offer.app.latest(for: AppModel.osVersion)?.version ?? "Nothing for this version of iOS")
                }
            }
            if offers.count > 1 {
                Toggle("Prefer \(listed.source.name) for updates", systemImage: "star", isOn: Binding(get: { listed.source.isPreferred(for: listed.app.bundleIdentifier) }, set: prefer))
            }
        } label: {
            HStack(spacing: Space.small) {
                Text(current).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
        }
        .menuOrder(.fixed)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .font(.subheadline.weight(.medium))
        .accessibilityLabel("Source and version")
        .accessibilityValue(current)
    }

    private func prefer(_ isOn: Bool) {
        do { try model.sources.prefer(isOn ? listed.source.url : nil, for: listed.app.bundleIdentifier) } catch { model.report("The preferred source wasn't saved", error) }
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
            // In a list, the whole row would be the button otherwise.
            if isCut { Button("more") { isExpanded = true }.buttonStyle(.borderless) }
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
