import Foundation
import Observation

public struct CertificateRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let summary: CertificateSummary
    public let importedAt: Date
    public fileprivate(set) var nickname: String?

    /// What the user calls this certificate, or the name Apple gave it.
    public var name: String { nickname ?? summary.commonName }
}

/// Lists imported certificates. Only public facts are kept on disk; the P12 and its password are in the secret store.
@MainActor @Observable
public final class CertificateManager {
    private struct Secret: Codable {
        let p12: Data
        let password: String
    }

    public private(set) var records: [CertificateRecord] = []
    /// Set when saved data couldn't be read at launch.
    public private(set) var loadProblem: String?

    private let file: VersionedFile<[CertificateRecord]>
    private let secrets: any SecretStore

    public init(layout: StorageLayout, secrets: any SecretStore) {
        file = VersionedFile(url: layout.certificates)
        self.secrets = secrets
        do { records = try file.load() ?? [] } catch { loadProblem = error.localizedDescription }
    }

    /// Checks the password, and that `profile` includes the certificate, then stores the certificate.
    /// Importing the same certificate again replaces it, and keeps its nickname unless there is a new one.
    @discardableResult
    public func add(p12: Data, password: String, nickname: String = "", profile: ProvisioningProfile? = nil) throws -> CertificateRecord {
        let identity = try SigningIdentity(p12: p12, password: password)
        if let profile, !profile.contains(certificateFingerprint: identity.summary.fingerprint) { throw CertificateError.notInProfile }
        let existing = records.first { $0.summary.fingerprint == identity.summary.fingerprint }
        let record = CertificateRecord(id: existing?.id ?? UUID(), summary: identity.summary, importedAt: Date(), nickname: Self.clean(nickname) ?? existing?.nickname)
        try secrets.save(JSONEncoder().encode(Secret(p12: p12, password: password)), for: record.id.uuidString)
        try update(records.filter { $0.id != record.id } + [record])
        return record
    }

    /// An empty nickname brings back the certificate's own name.
    public func rename(_ id: UUID, to nickname: String) throws {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var changed = records
        changed[index].nickname = Self.clean(nickname)
        try update(changed)
    }

    private static func clean(_ nickname: String) -> String? {
        let text = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public func remove(_ id: UUID) throws {
        try secrets.delete(id.uuidString)
        try update(records.filter { $0.id != id })
    }

    /// Decrypts the private key into memory. Keep the result only as long as signing takes.
    public func identity(for id: UUID) throws -> SigningIdentity {
        let secret = try JSONDecoder().decode(Secret.self, from: secrets.read(id.uuidString))
        return try SigningIdentity(p12: secret.p12, password: secret.password)
    }

    private func update(_ records: [CertificateRecord]) throws {
        try file.save(records)
        self.records = records
    }
}
