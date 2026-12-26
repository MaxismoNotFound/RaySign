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

/// The user's sources and their catalogs.
@MainActor @Observable
public final class SourceManager {
    public private(set) var sources: [SourceRecord] = []
    public private(set) var catalogs: [URL: SourceCatalog] = [:]
    public private(set) var refreshing: Set<URL> = []
    public private(set) var loadProblem: String?

    private let file: VersionedFile<[SourceRecord]>
    private let folder: URL
    private let loader: any SourceLoading

    public init(layout: StorageLayout, loader: any SourceLoading = SourceLoader()) {
        file = VersionedFile(url: layout.sources)
        folder = layout.catalogFolder
        self.loader = loader
        do {
            sources = try file.load() ?? []
        } catch {
            loadProblem = error.localizedDescription
        }
        for index in sources.indices {
            if let data = try? Data(contentsOf: cacheURL(sources[index].url)), let catalog = try? SourceParser.parse(data) {
                catalogs[sources[index].url] = catalog
            } else {
                // Without a usable cached copy, "not modified" would be no answer.
                sources[index].etag = nil
            }
        }
    }

    public var isRefreshing: Bool { !refreshing.isEmpty }
    /// The most recent successful refresh of any source.
    public var lastRefresh: Date? { sources.compactMap(\.refreshedAt).max() }

    /// Downloads and checks a source before adding it.
    @discardableResult
    public func add(_ input: String) async throws -> SourceRecord {
        let url = try SourceAddress.normalize(input)
        if let existing = source(url) { throw SourceError.alreadyAdded(existing.name) }
        refreshing.insert(url)
        defer { refreshing.remove(url) }
        guard case .content(let data, let etag) = try await loader.load(url, etag: nil) else { throw SourceError.notJSON }
        let catalog = try await Self.parse(data)
        // Another import may have added it while this one was loading.
        if let existing = source(url) { throw SourceError.alreadyAdded(existing.name) }
        try cache(data, for: url)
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
        guard let record = source(url), refreshing.insert(url).inserted else { return }
        defer { refreshing.remove(url) }
        do {
            switch try await loader.load(url, etag: record.etag) {
            case .notModified:
                try change(url) { $0.refreshedAt = Date(); $0.problem = nil }
            case .content(let data, let etag):
                let catalog = try await Self.parse(data)
                guard source(url) != nil else { return }
                try cache(data, for: url)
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

    private func cache(_ data: Data, for url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: cacheURL(url), options: .atomic)
    }

    private func cacheURL(_ url: URL) -> URL {
        folder.appendingPathComponent(Data(url.absoluteString.utf8).sha256Hex).appendingPathExtension("json")
    }

    private nonisolated static func parse(_ data: Data) async throws -> SourceCatalog { try SourceParser.parse(data) }
}
