import Foundation

public struct AvailableUpdate: Hashable, Identifiable, Sendable {
    public let app: LibraryApp
    public let recordedVersion: String
    public let version: SourceVersion
    public let sourceApp: SourceApp
    public let sourceURL: URL
    public let sourceName: String
    /// Other sources that offer the same or an older update.
    public let otherSources: [String]

    public var id: String { app.metadata.bundleIdentifier }
}

/// An app that sources list, but whose versions can't be compared.
public struct IncomparableApp: Hashable, Identifiable, Sendable {
    public let app: LibraryApp
    public let recordedVersion: String?
    public let sourceVersion: String?
    public let sourceName: String

    public var id: String { app.metadata.bundleIdentifier }
}

public struct UpdateReport: Sendable, Equatable {
    public var updates: [AvailableUpdate] = []
    public var incomparable: [IncomparableApp] = []
}

/// Compares versions recorded in the library with versions published by sources. It knows nothing
/// about what is installed, because iOS doesn't let apps see that.
public enum UpdateFinder {
    private struct Candidate {
        let version: SourceVersion
        let parsed: AppVersion
        let sourceApp: SourceApp
        let source: SourceRecord
    }

    public static func find(
        library: [LibraryApp], sources: [SourceRecord], catalogs: [URL: SourceCatalog], osVersion: AppVersion
    ) -> UpdateReport {
        let recorded = Dictionary(grouping: library, by: \.metadata.bundleIdentifier)
        var offers: [String: [(SourceRecord, SourceApp)]] = [:]
        for source in sources {
            for app in catalogs[source.url]?.apps ?? [] where recorded[app.bundleIdentifier] != nil { offers[app.bundleIdentifier, default: []].append((source, app)) }
        }

        var report = UpdateReport()
        for (identifier, entries) in recorded {
            guard let offered = offers[identifier], let app = newest(entries) else { continue }
            guard let recordedText = app.metadata.version, let recorded = AppVersion(recordedText) else {
                report.incomparable.append(IncomparableApp(
                    app: app, recordedVersion: app.metadata.version,
                    sourceVersion: offered[0].1.latest(for: osVersion)?.version, sourceName: offered[0].0.name
                ))
                continue
            }
            var candidates: [Candidate] = []
            var unreadable: (String, String)?
            for (source, sourceApp) in offered {
                guard let version = sourceApp.latest(for: osVersion) else { continue }
                if let parsed = AppVersion(version.version) {
                    candidates.append(Candidate(version: version, parsed: parsed, sourceApp: sourceApp, source: source))
                } else {
                    unreadable = unreadable ?? (version.version, source.name)
                }
            }
            let newer = candidates.filter { isNewer($0, than: recorded, build: app.metadata.build) }
            // The first of equally new versions wins, which follows the user's source order.
            if let best = newer.reduce(nil as Candidate?, { best, next in best.map { $0.parsed < next.parsed ? next : $0 } ?? next }) {
                report.updates.append(AvailableUpdate(
                    app: app, recordedVersion: recordedText, version: best.version, sourceApp: best.sourceApp,
                    sourceURL: best.source.url, sourceName: best.source.name,
                    otherSources: newer.filter { $0.source.url != best.source.url }.map(\.source.name)
                ))
            } else if candidates.isEmpty, let unreadable {
                report.incomparable.append(IncomparableApp(
                    app: app, recordedVersion: recordedText, sourceVersion: unreadable.0, sourceName: unreadable.1
                ))
            }
        }
        report.updates.sort { ($0.version.date ?? .distantPast, $1.app.metadata.name) > ($1.version.date ?? .distantPast, $0.app.metadata.name) }
        report.incomparable.sort { $0.app.metadata.name < $1.app.metadata.name }
        return report
    }

    /// Several imports of one app count as its newest version.
    private static func newest(_ entries: [LibraryApp]) -> LibraryApp? {
        entries.max { left, right in
            let versions = (left.metadata.version.flatMap(AppVersion.init), right.metadata.version.flatMap(AppVersion.init))
            switch versions {
            case let (left?, right?) where left != right: return left < right
            case (nil, _?): return true
            case (_?, nil): return false
            default: return left.importedAt < right.importedAt
            }
        }
    }

    /// Build numbers only decide between equal versions, and only when the source states one.
    private static func isNewer(_ candidate: Candidate, than recorded: AppVersion, build: String?) -> Bool {
        if candidate.parsed != recorded { return candidate.parsed > recorded }
        guard let offered = candidate.version.build.flatMap(AppVersion.init), let current = build.flatMap(AppVersion.init) else { return false }
        return offered > current
    }
}
