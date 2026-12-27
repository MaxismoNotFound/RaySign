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

    public var id: URL { url }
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

/// The user's sources and their catalogs.
@MainActor @Observable
public final class SourceManager {
    public private(set) var sources: [SourceRecord] = []
    public private(set) var catalogs: [URL: SourceCatalog] = [:] { didSet { revision += 1 } }
    /// Changes with the catalogs, and is quicker to compare.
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
        let ranked = listedApps.enumerated()
            .map { (listed: $1, rank: [seed, $1.app.bundleIdentifier.hashValue].hashValue, position: $0) }
            .sorted { ($0.rank, $0.position) < ($1.rank, $1.position) }
        var seen = Set<String>(), chosen: [ListedApp] = []
        // Checks only as many apps as it needs, because a source can list thousands.
        for (listed, _, _) in ranked where listed.app.latest(for: osVersion)?.downloadURL != nil {
            if chosen.count >= count { break }
            if seen.insert(listed.app.bundleIdentifier).inserted { chosen.append(listed) }
        }
        return chosen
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
