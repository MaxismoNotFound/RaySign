import Foundation

public struct AvailableUpdate: Hashable, Identifiable, Sendable {
    public let app: LibraryApp
    public let recordedVersion: String
    public let version: SourceVersion
    public let offer: ListedApp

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
    /// Newer versions that are in the library but not signed yet, although an older one is.
    public var downloaded: [LibraryApp] = []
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
            guard var offered = offers[identifier], let app = newest(entries) else { continue }
            if let preferred = sources.first(where: { $0.isPreferred(for: identifier) }) {
                // Until it has loaded, it may still list the app.
                guard catalogs[preferred.url] != nil else { continue }
                if let offer = offered.first(where: { $0.0.url == preferred.url }) { offered = [offer] }
            }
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
            let newer = candidates.filter { isNewer($0.parsed, build: $0.version.build, than: recorded, build: app.metadata.build) }
            let direct = newer.filter { $0.version.downloadURL != nil }
            // The first of equally new versions wins, which follows the user's source order.
            if let best = (direct.isEmpty ? newer : direct).reduce(nil as Candidate?, { best, next in best.map { $0.parsed < next.parsed ? next : $0 } ?? next }) {
                report.updates.append(AvailableUpdate(
                    app: app, recordedVersion: recordedText, version: best.version,
                    offer: ListedApp(source: best.source, app: best.sourceApp)
                ))
            } else if candidates.isEmpty, let unreadable {
                report.incomparable.append(IncomparableApp(
                    app: app, recordedVersion: recordedText, sourceVersion: unreadable.0, sourceName: unreadable.1
                ))
            }
        }
        let updated = Set(report.updates.map(\.id))
        report.downloaded = recorded.values.compactMap { entries in
            guard let app = newest(entries), !updated.contains(app.metadata.bundleIdentifier) else { return nil }
            let signed = entries.filter { $0.history.contains { $0.signedApp != nil } }
            return signed.isEmpty || signed.contains { ($0.metadata.version, $0.metadata.build) == (app.metadata.version, app.metadata.build) } ? nil : app
        }
        report.downloaded.sort { $0.importedAt > $1.importedAt }
        report.updates.sort { ($0.version.date ?? .distantPast, $1.app.metadata.name) > ($1.version.date ?? .distantPast, $0.app.metadata.name) }
        report.incomparable.sort { $0.app.metadata.name < $1.app.metadata.name }
        return report
    }

    /// Whether the version is newer than what the library has of the app. False when it has nothing, or when they can't be compared.
    public static func isUpdate(_ version: SourceVersion, of bundleIdentifier: String, in library: [LibraryApp]) -> Bool {
        guard let app = newest(library.filter { $0.metadata.bundleIdentifier == bundleIdentifier }),
              let recorded = app.metadata.version.flatMap(AppVersion.init), let offered = AppVersion(version.version) else { return false }
        return isNewer(offered, build: version.build, than: recorded, build: app.metadata.build)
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
    private static func isNewer(_ version: AppVersion, build offeredBuild: String?, than recorded: AppVersion, build: String?) -> Bool {
        if version != recorded { return version > recorded }
        guard let offered = offeredBuild.flatMap(AppVersion.init), let current = build.flatMap(AppVersion.init) else { return false }
        return offered > current
    }
}
