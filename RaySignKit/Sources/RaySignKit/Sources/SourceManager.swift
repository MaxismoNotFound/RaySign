import Foundation
import Observation

public struct SourceRecord: Codable, Hashable, Identifiable, Sendable {
    public let url: URL
    public internal(set) var name: String
    public let addedAt: Date
    /// Last time the server confirmed or delivered the catalog.
    public internal(set) var refreshedAt: Date?
    /// Why the last refresh failed. The older catalog stays available.
    public internal(set) var problem: String?
    var etag: String?
    /// Bundle identifiers of the apps for which the user prefers this source. Optional, so sources saved before this existed still open.
    var preferredApps: Set<String>?

    public var id: URL { url }
    public func isPreferred(for bundleIdentifier: String) -> Bool { preferredApps?.contains(bundleIdentifier) == true }
}

/// One app as one source lists it.
public struct ListedApp: Hashable, Identifiable, Sendable {
    public let source: SourceRecord
    public let app: SourceApp

    public init(source: SourceRecord, app: SourceApp) {
        self.source = source
        self.app = app
    }

    public var id: String { "\(source.url.absoluteString) \(app.id)" }
}

extension [ListedApp] {
    /// Each app once, in the order of its first entry.
    public func onePerApp(for osVersion: AppVersion) -> [ListedApp] {
        let offers = Dictionary(grouping: self, by: \.app.bundleIdentifier)
        var seen = Set<String>()
        return compactMap { seen.insert($0.app.bundleIdentifier).inserted ? offers[$0.app.bundleIdentifier]?.best(for: osVersion) : nil }
    }

    /// For entries of one app: the one of the preferred source, or else the newest version that can be downloaded.
    /// The first of equally new versions wins, which follows the user's source order.
    func best(for osVersion: AppVersion) -> ListedApp? {
        // Most apps are in one source only, and comparing versions takes time.
        if count < 2 { return first }
        if let preferred = first(where: { $0.source.isPreferred(for: $0.app.bundleIdentifier) }) { return preferred }
        var best: (listed: ListedApp, version: AppVersion?)?
        for listed in self {
            guard let latest = listed.app.latest(for: osVersion), latest.downloadURL != nil else { continue }
            let version = AppVersion(latest.version)
            if let current = best {
                guard let version, current.version.map({ $0 < version }) ?? true else { continue }
            }
            best = (listed, version)
        }
        return best?.listed ?? first
    }
}

/// The user's sources and their catalogs.
@MainActor @Observable
public final class SourceManager {
    public private(set) var sources: [SourceRecord] = []
    public private(set) var catalogs: [URL: SourceCatalog] = [:] { didSet { revision += 1 } }
    /// Changes with the catalogs and the preferred sources, and is quicker to compare.
    public private(set) var revision = 0
    public private(set) var refreshing: Set<URL> = []
    public private(set) var loadProblem: String?

    private let file: VersionedFile<[SourceRecord]>
    private let folder: URL
    private let loader: any SourceLoading
    private var restoring: Task<Void, Never>?

    public init(layout: StorageLayout, loader: any SourceLoading = SourceLoader()) {
        file = VersionedFile(url: layout.sources)
        folder = layout.catalogFolder
        self.loader = loader
        do {
            sources = try file.load() ?? []
        } catch {
            loadProblem = error.localizedDescription
        }
        // Large catalogs take seconds to read, so the app starts without them.
        refreshing = Set(sources.map(\.url))
        restoring = Task { await restore() }
    }

    /// Returns once the catalogs saved on the device are loaded.
    public func restored() async { await restoring?.value }

    private func restore() async {
        for url in sources.map(\.url) {
            let catalog = await Self.read(cacheURL(url))
            refreshing.remove(url)
            // The source may have been removed, or added again, in the meantime.
            guard let index = sources.firstIndex(where: { $0.url == url }), catalogs[url] == nil else { continue }
            if let catalog { catalogs[url] = catalog } else {
                // Without a usable cached copy, "not modified" would be no answer.
                sources[index].etag = nil
            }
        }
    }

    public var isRefreshing: Bool { !refreshing.isEmpty }
    /// The most recent successful refresh of any source.
    public var lastRefresh: Date? { sources.compactMap(\.refreshedAt).max() }

    /// Every app of every source, in the order of the sources.
    public var listedApps: [ListedApp] {
        sources.flatMap { source in (catalogs[source.url]?.apps ?? []).map { ListedApp(source: source, app: $0) } }
    }

    /// Random apps that this device can download, each only once. The same `seed` keeps the same order,
    /// so the selection doesn't jump around while the screen updates.
    public func discover(_ count: Int, seed: Int, osVersion: AppVersion) -> [ListedApp] {
        let ranked = Dictionary(grouping: listedApps, by: \.app.bundleIdentifier)
            .map { (offers: $1, rank: [seed, $0.hashValue].hashValue) }
            .sorted { $0.rank < $1.rank }
        var chosen: [ListedApp] = []
        // Checks only as many apps as it needs, because a source can list thousands.
        for (offers, _) in ranked {
            if chosen.count >= count { break }
            if let best = offers.best(for: osVersion), best.app.latest(for: osVersion)?.downloadURL != nil { chosen.append(best) }
        }
        return chosen
    }

    /// The entries of one app, in the order of the sources.
    public func offers(of bundleIdentifier: String) -> [ListedApp] {
        sources.compactMap { source in
            catalogs[source.url]?.apps.first { $0.bundleIdentifier == bundleIdentifier }.map { ListedApp(source: source, app: $0) }
        }
    }

    /// Makes one source the only one that updates of an app come from, for as long as it lists the app. Nil allows every source again.
    public func prefer(_ url: URL?, for bundleIdentifier: String) throws {
        var records = sources
        for index in records.indices {
            records[index].preferredApps?.remove(bundleIdentifier)
            if records[index].url == url { records[index].preferredApps = (records[index].preferredApps ?? []).union([bundleIdentifier]) }
        }
        try save(records)
        revision += 1
    }

    /// Downloads and checks a source before adding it.
    @discardableResult
    public func add(_ input: String) async throws -> SourceRecord {
        let url = try SourceAddress.normalize(input)
        if let existing = source(url) { throw SourceError.alreadyAdded(existing.name) }
        refreshing.insert(url)
        defer { refreshing.remove(url) }
        guard case .content(let data, let etag) = try await loader.load(url, etag: nil) else { throw SourceError.notJSON }
        let catalog = try await Self.parse(data, savingTo: cacheURL(url))
        // Another import may have added it while this one was loading.
        if let existing = source(url) { throw SourceError.alreadyAdded(existing.name) }
        let record = SourceRecord(url: url, name: catalog.name, addedAt: Date(), refreshedAt: Date(), etag: etag)
        try save(sources + [record])
        catalogs[url] = catalog
        return record
    }

    public func remove(_ url: URL) throws {
        try save(sources.filter { $0.url != url })
        catalogs[url] = nil
        // A leftover cache file is harmless and is replaced if the source is added again.
        try? FileManager.default.removeItem(at: cacheURL(url))
    }

    /// Refreshes every source at once. Failures are recorded on each source.
    public func refreshAll() async {
        await withTaskGroup(of: Void.self) { group in
            for url in sources.map(\.url) { group.addTask { await self.refresh(url) } }
        }
    }

    public func refresh(_ url: URL) async {
        await restored()
        guard let record = source(url), refreshing.insert(url).inserted else { return }
        defer { refreshing.remove(url) }
        do {
            switch try await loader.load(url, etag: record.etag) {
            case .notModified:
                try change(url) { $0.refreshedAt = Date(); $0.problem = nil }
            case .content(let data, let etag):
                let catalog = try await Self.parse(data, savingTo: cacheURL(url))
                guard source(url) != nil else { return }
                catalogs[url] = catalog
                try change(url) {
                    $0.name = catalog.name
                    $0.etag = etag
                    $0.refreshedAt = Date()
                    $0.problem = nil
                }
            }
        } catch is CancellationError {
            // The user left or pulled again; the previous state still holds.
        } catch {
            guard let index = sources.firstIndex(where: { $0.url == url }) else { return }
            sources[index].problem = error.localizedDescription
        }
    }

    private func source(_ url: URL) -> SourceRecord? { sources.first { $0.url == url } }

    private func change(_ url: URL, _ edit: (inout SourceRecord) -> Void) throws {
        var records = sources
        guard let index = records.firstIndex(where: { $0.url == url }) else { return }
        edit(&records[index])
        try save(records)
    }

    private func save(_ records: [SourceRecord]) throws {
        try file.save(records)
        sources = records
    }

    private func cacheURL(_ url: URL) -> URL {
        folder.appendingPathComponent(Data(url.absoluteString.utf8).sha256Hex).appendingPathExtension("json")
    }

    // Both run off the main actor, so the screen keeps moving.

    private nonisolated static func parse(_ data: Data, savingTo file: URL) async throws -> SourceCatalog {
        let catalog = try SourceParser.parse(data)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return catalog
    }

    private nonisolated static func read(_ file: URL) async -> SourceCatalog? {
        (try? Data(contentsOf: file)).flatMap { try? SourceParser.parse($0) }
    }
}
