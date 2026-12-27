import Foundation

/// Where to get the same version of an app again after its files were deleted.
public struct Redownload: Sendable {
    public enum Problem: LocalizedError, Equatable {
        case notFromSource
        case sourceRemoved(String)
        case sourceNotLoaded(String)
        case notListed(String)
        case noDownload(String)

        public var errorDescription: String? {
            switch self {
            case .notFromSource: "This app didn't come from a source. To sign it again, import its IPA from Files."
            case .sourceRemoved(let source): "This app came from \(source), which you removed. To sign it again, add the source or import the IPA from Files."
            case .sourceNotLoaded(let source): "\(source) hasn't loaded, so the app can't be downloaded again yet."
            case .notListed(let source): "\(source) no longer offers this version. To sign it again, import its IPA from Files."
            case .noDownload(let source): "\(source) doesn't offer a direct download for this version."
            }
        }
    }

    public let source: SourceRecord
    public let app: SourceApp
    public let url: URL

    /// Throws a `Problem` that says why there is none.
    public static func find(_ app: LibraryApp, sources: [SourceRecord], catalogs: [URL: SourceCatalog]) throws -> Redownload {
        guard let origin = app.origin else { throw Problem.notFromSource }
        guard let source = sources.first(where: { $0.url == origin.sourceURL }) else { throw Problem.sourceRemoved(origin.sourceName) }
        guard let catalog = catalogs[source.url] else { throw Problem.sourceNotLoaded(source.name) }
        guard let listed = catalog.apps.first(where: { $0.bundleIdentifier == app.metadata.bundleIdentifier }),
              let recorded = app.metadata.version else { throw Problem.notListed(source.name) }
        let versions = listed.versions.filter { offered in
            offered.version == recorded || AppVersion(recorded).map { $0 == AppVersion(offered.version) } == true
        }
        // Sources don't always state the build, or state another one than the file has.
        guard let version = versions.first(where: { $0.build != nil && $0.build == app.metadata.build }) ?? versions.first else {
            throw Problem.notListed(source.name)
        }
        guard let url = version.downloadURL else { throw Problem.noDownload(source.name) }
        return Redownload(source: source, app: listed, url: url)
    }
}
