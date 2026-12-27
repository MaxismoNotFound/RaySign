import RaySignKit
import SwiftUI

/// Random apps from the user's sources, as a row of cards.
struct DiscoverSection: View {
    @Environment(AppModel.self) private var model
    let seed: Int
    /// The cards of this seed have risen into place, and must not do it again when they scroll back.
    @State private var dealtSeed: Int?

    var body: some View {
        let apps = model.sources.discover(10, seed: seed, osVersion: AppModel.osVersion)
        Section("Discover apps") {
            if !apps.isEmpty {
                ScrollView(.horizontal) {
                    // Lazy, so only the screenshots that show are in memory.
                    LazyHStack(spacing: Space.small) {
                        ForEach(Array(apps.enumerated()), id: \.element.id) { index, listed in
                            DiscoverCard(listed: listed).recedesAtEdges().entrance(index, isNew: dealtSeed != seed)
                        }
                    }
                        .scrollTargetLayout()
                        .frame(height: DiscoverCard.height)
                }
                .task(id: seed) { dealtSeed = seed }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                // Leaves room for the edge of the card on each side.
                .safeAreaPadding(.horizontal, 28)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } else {
                Group {
                    if model.sources.isRefreshing {
                        HStack(spacing: Space.medium) { ProgressView(); Text("Loading your sources…") }
                    } else if model.sources.sources.isEmpty {
                        Text("Add a source, and apps from it appear here.").foregroundStyle(.secondary)
                        Button("Add source", systemImage: "plus") { model.pendingSource = PendingSource(text: "") }
                    } else {
                        Text("Your sources offer no apps for this device.").foregroundStyle(.secondary)
                    }
                }
                .blurredRows()
            }
        }
    }
}

private struct DiscoverCard: View {
    @Environment(AppModel.self) private var model
    let listed: ListedApp

    var body: some View {
        let app = listed.app
        ZStack(alignment: .bottom) {
            NavigationLink(value: listed.route) { artwork }
                .accessibilityLabel("\(app.name), \(app.tagline)")
            HStack(spacing: Space.small) {
                NavigationLink(value: listed.route) {
                    HStack(spacing: Space.medium) {
                        AppIcon(url: app.iconURL, size: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.title3.weight(.semibold))
                            Text(app.tagline).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .accessibilityHidden(true)
                GetButton(listed: listed).buttonStyle(.bordered)
            }
            .padding(Space.large)
            .background(.regularMaterial)
        }
        .buttonStyle(PressableStyle())
        .clipShape(.rect(cornerRadius: 28))
        .zoomSource(listed.route)
        .animates(model.appStore[app.bundleIdentifier])
        .task { model.appStore.load(app.bundleIdentifier) }
        .containerRelativeFrame(.horizontal) { width, _ in min(width, 440) }
    }

    static let height: CGFloat = 440

    /// The App Store's banner above some screenshots, only a screenshot, or the icon on the app's own color.
    private var artwork: some View {
        let tint = Color(hex: listed.app.tintColor) ?? .ray, listing = model.appStore[listed.app.bundleIdentifier]
        let screenshots = model.appStore.screenshots(of: listed.app)
        return Rectangle()
            .fill(LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(height: Self.height)
            .overlay {
                if let banner = listing?.banner {
                    VStack(spacing: Space.medium) {
                        AppStoreBanner(url: banner)
                        // Wider than a phone's card, so the screenshots are tall enough to run under the
                        // details at the bottom, which have nothing to blur otherwise.
                        ScreenshotStrip(urls: screenshots).frame(width: 400)
                    }
                    .frame(height: Self.height, alignment: .top)
                } else if let screenshot = screenshots.first {
                    RemoteImage(url: screenshot, box: CGSize(width: 440, height: Self.height), shines: true) { Color.clear }
                        .frame(height: Self.height, alignment: .top)
                } else {
                    AppIcon(url: listed.app.iconURL, size: 150).shadow(radius: 12, y: 6)
                }
            }
            .clipped()
            .contentShape(.rect)
    }
}
