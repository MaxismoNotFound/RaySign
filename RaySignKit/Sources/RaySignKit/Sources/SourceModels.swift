import Foundation

public struct SourceVersion: Hashable, Sendable {
    public let version: String
    public let build: String?
    public let date: Date?
    public let notes: String?
    /// Nil for apps that are only distributed through AltStore PAL or behind a paywall.
    public let downloadURL: URL?
    public let size: Int64?
    public let minimumOSVersion: String?
    public let maximumOSVersion: String?

    /// Both limits are inclusive.
    public func supports(osVersion: AppVersion) -> Bool {
        if let minimumOSVersion, let minimum = AppVersion(minimumOSVersion), osVersion < minimum { return false }
        if let maximumOSVersion, let maximum = AppVersion(maximumOSVersion), osVersion > maximum { return false }
        return true
    }
}

public struct SourceApp: Hashable, Sendable, Identifiable {
    public let bundleIdentifier: String
    public let name: String
    public let developer: String?
    public let subtitle: String?
    public let summary: String?
    public let iconURL: URL?
    public let tintColor: String?
    public let category: String?
    public let screenshots: [URL]
    /// In the order of the source, which lists the latest version first.
    public let versions: [SourceVersion]
    public let entitlements: [String]
    /// Privacy permissions and the reason the developer gives for each.
    public let privacy: [String: String]

    public var id: String { bundleIdentifier }

    /// The first listed version this device can run.
    public func latest(for osVersion: AppVersion) -> SourceVersion? { versions.first { $0.supports(osVersion: osVersion) } }
}

public struct SourceNews: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let caption: String?
    public let date: Date?
    public let url: URL?
    public let appID: String?
}

public struct SourceCatalog: Hashable, Sendable {
    public let name: String
    public let subtitle: String?
    public let summary: String?
    public let iconURL: URL?
    public let website: URL?
    public let tintColor: String?
    public let featured: [String]
    public let apps: [SourceApp]
    public let news: [SourceNews]
    /// Entries that were skipped or incomplete, in words the user can pass on to the source's author.
    public let issues: [String]
}
