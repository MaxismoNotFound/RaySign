import Foundation
import Observation

/// Looks for a newer RaySign in the source that RaySign publishes for other signers.
@MainActor @Observable
public final class SelfUpdater {
    /// As published. The running app may have another one, given by whatever signed it.
    public nonisolated static let bundleIdentifier = "app.raysign.ios"
    public nonisolated static let source = URL(string: "https://raw.githubusercontent.com/MaxismoNotFound/RaySign/main/altsource.json")!

    public private(set) var update: ListedApp?
    public private(set) var isChecking = false
    /// Whether the last check succeeded. Only then does no `update` mean that this version is the newest.
    public private(set) var hasChecked = false
    public private(set) var problem: String?

    private let version: String
    private let osVersion: AppVersion
    private let loader: any SourceLoading

    public init(version: String, osVersion: AppVersion, loader: any SourceLoading = SourceLoader()) {
        self.version = version
        self.osVersion = osVersion
        self.loader = loader
    }

    /// An update that was found stays when a later check fails.
    public func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            guard case .content(let data, _) = try await loader.load(Self.source, etag: nil) else { throw SourceError.notJSON }
            let catalog = try SourceParser.parse(data)
            let app = catalog.apps.first { $0.bundleIdentifier == Self.bundleIdentifier }
            if let app, let offered = app.latest(for: osVersion).flatMap({ AppVersion($0.version) }), let current = AppVersion(version), offered > current {
                update = ListedApp(source: SourceRecord(url: Self.source, name: catalog.name, addedAt: Date()), app: app)
            } else {
                update = nil
            }
            hasChecked = true
            problem = nil
        } catch is CancellationError {
            // The user left or pulled again; the previous state still holds.
        } catch {
            hasChecked = false
            problem = error.localizedDescription
        }
    }
}
