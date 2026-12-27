import RaySignKit
import SwiftUI

/// The App Store's details of the apps that were on the screen, by bundle identifier.
@MainActor @Observable
final class AppStoreListings {
    private var listings: [String: AppStoreListing] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    private let lookup = AppStoreLookup()

    subscript(_ bundleIdentifier: String) -> AppStoreListing? { listings[bundleIdentifier] }

    /// Asks once for each app. Goes on when the view that asked disappears, because the next one needs the same answer.
    func load(_ bundleIdentifier: String) {
        guard asked.insert(bundleIdentifier).inserted else { return }
        Task {
            do {
                listings[bundleIdentifier] = try await lookup.listing(for: bundleIdentifier, country: Locale.current.region?.identifier ?? "us")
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
