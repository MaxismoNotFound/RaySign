import Foundation
import Observation

/// Stores provisioning profiles as the original files Apple issued.
@MainActor @Observable
public final class ProfileManager {
    public private(set) var profiles: [ProvisioningProfile] = []
    public private(set) var loadProblem: String?

    private let folder: URL

    public init(layout: StorageLayout) {
        folder = layout.profileFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            var unreadable = 0
            for file in files where file.pathExtension == "mobileprovision" {
                do { profiles.append(try ProvisioningProfile(data: Data(contentsOf: file))) } catch { unreadable += 1 }
            }
            if unreadable > 0 { loadProblem = "Some provisioning profiles couldn't be read (\(unreadable)). Import them again." }
            sort()
        } catch {
            loadProblem = error.localizedDescription
        }
    }

    /// Importing a profile with the same identifier replaces the stored one.
    @discardableResult
    public func add(_ data: Data) throws -> ProvisioningProfile {
        let profile = try ProvisioningProfile(data: data)
        try data.write(to: url(for: profile.id), options: .atomic)
        profiles.removeAll { $0.id == profile.id }
        profiles.append(profile)
        sort()
        return profile
    }

    public func remove(_ id: String) throws {
        try FileManager.default.removeItem(at: url(for: id))
        profiles.removeAll { $0.id == id }
    }

    /// Profiles that include a certificate, usable ones first.
    public func profiles(containing fingerprint: String) -> [ProvisioningProfile] {
        profiles.filter { $0.contains(certificateFingerprint: fingerprint) }
    }

    private func sort() {
        profiles.sort { ($0.isExpired() ? 1 : 0, $0.name, $0.id) < ($1.isExpired() ? 1 : 0, $1.name, $1.id) }
    }

    // The identifier comes from the file, so it is hashed rather than used as a path.
    private func url(for id: String) -> URL {
        folder.appendingPathComponent(Data(id.utf8).sha256Hex).appendingPathExtension("mobileprovision")
    }
}
