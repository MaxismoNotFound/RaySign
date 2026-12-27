import Foundation

/// What the App Store says about an app.
public struct AppStoreListing: Hashable, Sendable {
    public let name: String
    public let developer: String?
    public let summary: String?
    public let category: String?
    public let version: String?
    public let updatedAt: Date?
    public let ageRating: String?
    public let price: String?
    /// From 0 to 5.
    public let rating: Double?
    public let ratingCount: Int?
    public let page: URL?
    public let screenshots: [URL]
    /// The wide picture at the top of the app's page. Many apps have none. See `AppStoreLookup.banner(of:)`.
    public var banner: URL?
}

/// Finds apps in the App Store by their bundle identifier, which is all that Apple gets.
public struct AppStoreLookup: Sendable {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    /// Without the banner, which takes much longer to find. Nil when the app isn't in the store of `country`, a code
    /// such as "it", nor in the American one.
    public func listing(for bundleIdentifier: String, country: String) async throws -> AppStoreListing? {
        for country in country.lowercased() == "us" ? ["us"] : [country.lowercased(), "us"] {
            var address = URLComponents(string: "https://itunes.apple.com/lookup")!
            address.queryItems = [URLQueryItem(name: "bundleId", value: bundleIdentifier), URLQueryItem(name: "country", value: country)]
            guard let url = address.url, let listing = try Self.listing(in: await data(URLRequest(url: url))) else { continue }
            return listing
        }
        return nil
    }

    /// The lookup doesn't include the banner, so this downloads the app's page.
    public func banner(of listing: AppStoreListing) async -> URL? {
        // shortcut: a saved page counts however old it is; check its age if apps keep showing old banners.
        guard let page = listing.page, let content = try? await data(URLRequest(url: page, cachePolicy: .returnCacheDataElseLoad)) else { return nil }
        return Self.banner(in: content)
    }

    private func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request, delegate: SecureRedirects())
        // Apple refuses requests for a while after too many of them.
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    // MARK: Reading the answers

    private struct Answer: Decodable {
        struct App: Decodable {
            let trackName: String
            let artistName, description, primaryGenreName, version, currentVersionReleaseDate: String?
            let trackContentRating, formattedPrice, trackViewUrl: String?
            let averageUserRating: Double?
            let userRatingCount: Int?
            let screenshotUrls, ipadScreenshotUrls: [String]?
        }
        let results: [App]
    }

    static func listing(in data: Data) throws -> AppStoreListing? {
        guard let app = try JSONDecoder().decode(Answer.self, from: data).results.first else { return nil }
        let screenshots = [app.screenshotUrls, app.ipadScreenshotUrls].lazy.compactMap { $0 }.first { !$0.isEmpty } ?? []
        return AppStoreListing(
            name: app.trackName, developer: app.artistName, summary: app.description, category: app.primaryGenreName, version: app.version,
            updatedAt: app.currentVersionReleaseDate.flatMap(ISO8601DateFormatter().date), ageRating: app.trackContentRating, price: app.formattedPrice,
            rating: app.averageUserRating, ratingCount: app.userRatingCount, page: app.trackViewUrl.flatMap(secure),
            // The address ends in the size, and the one in the answer is too small for the page of an app.
            screenshots: screenshots.compactMap(secure).map { $0.deletingLastPathComponent().appendingPathComponent("1400x1400bb.jpg") }
        )
    }

    /// Apple has no public service for banners, so this reads the page. If the page changes, there are just no banners.
    static func banner(in page: Data) -> URL? {
        let text = String(decoding: page, as: UTF8.self)
        guard let match = text.range(of: #""uber":\{[^{}]*"artwork":\{[^{}]*"template":"[^"]+"#, options: .regularExpression),
              let start = text[match].range(of: #""template":""#)?.upperBound else { return nil }
        // The sides of a banner are only decoration: Apple keeps the logo in the middle.
        let address = text[start..<match.upperBound].replacingOccurrences(of: "{w}x{h}", with: "1320x660").replacingOccurrences(of: "{f}", with: "jpg")
            .replacingOccurrences(of: "{c}", with: "sr")
        return secure(address).flatMap { $0.host?.hasSuffix(".mzstatic.com") == true ? $0 : nil }
    }

    private static func secure(_ address: String) -> URL? { URL(string: address).flatMap { $0.scheme == "https" ? $0 : nil } }
}
