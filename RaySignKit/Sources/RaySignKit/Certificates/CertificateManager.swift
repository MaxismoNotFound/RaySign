import Foundation
import Observation

public struct CertificateRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let summary: CertificateSummary
    public let importedAt: Date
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

    /// Checks the password and stores the certificate. Importing the same certificate again replaces it.
    @discardableResult
    public func add(p12: Data, password: String) throws -> CertificateRecord {
        let identity = try SigningIdentity(p12: p12, password: password)
        let existing = records.first { $0.summary.fingerprint == identity.summary.fingerprint }
        let record = CertificateRecord(id: existing?.id ?? UUID(), summary: identity.summary, importedAt: Date())
        try secrets.save(JSONEncoder().encode(Secret(p12: p12, password: password)), for: record.id.uuidString)
        try update(records.filter { $0.id != record.id } + [record])
        return record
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
