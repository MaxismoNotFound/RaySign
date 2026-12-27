import RaySignKit
import SwiftUI

/// The App Store's details of the apps that were on the screen, by bundle identifier.
@MainActor @Observable
final class AppStoreListings {
    private var listings: [String: AppStoreListing] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    private let lookup: AppStoreLookup = {
        let configuration = URLSessionConfiguration.default
        // Large enough for the pages with the banners, which take about 1 MB each.
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 100 << 20, directory: .cachesDirectory.appending(path: "AppStore"))
        return AppStoreLookup(configuration: configuration)
    }()

    subscript(_ bundleIdentifier: String) -> AppStoreListing? { listings[bundleIdentifier] }

    /// Those of the source, or else the App Store's once they are loaded.
    func screenshots(of app: SourceApp) -> [URL] { app.screenshots.isEmpty ? self[app.bundleIdentifier]?.screenshots ?? [] : app.screenshots }

    /// Asks once for each app. Goes on when the view that asked disappears, because the next one needs the same answer.
    func load(_ bundleIdentifier: String) {
        guard asked.insert(bundleIdentifier).inserted else { return }
        Task {
            do {
                guard let listing = try await lookup.listing(for: bundleIdentifier, country: Locale.current.region?.identifier ?? "us") else { return }
                // The screenshots don't wait for the banner.
                listings[bundleIdentifier] = listing
                if let banner = await lookup.banner(of: listing) { listings[bundleIdentifier]?.banner = banner }
            } catch {
                // Offline, or too many requests. The next view that shows the app tries again.
                asked.remove(bundleIdentifier)
            }
        }
    }
}

struct AppStoreBanner: View {
    let url: URL

    var body: some View {
        Color.clear.aspectRatio(2, contentMode: .fit)
            .overlay { RemoteImage(url: url, box: CGSize(width: 440, height: 220), shines: true) { Rectangle().fill(.quaternary) } }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// The banner as the top of an app's page in the App Store: edge to edge, up to the top of the screen,
/// fading into what is below. Its sides are cut, as the logo is in the middle.
struct AppStoreHero: View {
    let url: URL

    var body: some View {
        Color.clear.frame(height: 290)
            .overlay { RemoteImage(url: url, box: CGSize(width: 580, height: 290), shines: true) { Rectangle().fill(.quaternary) } }
            .clipped()
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .accessibilityHidden(true)
    }
}

/// The rows below "App Store" on an app's page.
struct AppStoreFacts: View {
    let listing: AppStoreListing

    var body: some View {
        if let summary = listing.summary { ExpandableText(text: summary) }
        if let developer = listing.developer { LabeledContent("Developer", value: developer) }
        if let category = listing.category { LabeledContent("Category", value: category) }
        if let rating = listing.ratingText { LabeledContent("Rating", value: rating) }
        if let age = listing.ageRating { LabeledContent("Age", value: age) }
        if let price = listing.price { LabeledContent("Price", value: price) }
        if let version = listing.version { LabeledContent("Latest version", value: version) }
        if let date = listing.updatedAt { LabeledContent("Updated") { Text(date, style: .date) } }
        if let page = listing.page { Link(destination: page) { Label("View in the App Store", systemImage: "arrow.up.forward.app") } }
    }
}

extension AppStoreListing {
    /// Nil until people have rated the app.
    var ratingText: String? {
        guard let rating, let ratingCount, ratingCount > 0 else { return nil }
        return "\(rating.formatted(.number.precision(.fractionLength(1)))) ★ (\(ratingCount.formatted(.number.notation(.compactName))))"
    }
}
