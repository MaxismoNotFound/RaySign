import Foundation

/// The choices behind one signing run, saved so they can be reused.
public struct SigningConfiguration: Codable, Hashable, Sendable {
    public var certificateID: UUID
    public var profileID: String
    public var options: SigningOptions

    public init(certificateID: UUID, profileID: String, options: SigningOptions) {
        self.certificateID = certificateID
        self.profileID = profileID
        self.options = options
    }
}

/// One signing attempt. Names are copied because certificates and profiles can be removed later.
public struct SigningRecord: Codable, Hashable, Identifiable, Sendable {
    public enum Outcome: Codable, Hashable, Sendable {
        case succeeded(SignedApp)
        case failed(String)
    }

    public let id: UUID
    public let date: Date
    public let configuration: SigningConfiguration
    public let certificateName: String
    public let profileName: String
    public let outcome: Outcome

    public init(id: UUID = UUID(), date: Date = Date(), configuration: SigningConfiguration, certificateName: String, profileName: String, outcome: Outcome) {
        self.id = id
        self.date = date
        self.configuration = configuration
        self.certificateName = certificateName
        self.profileName = profileName
        self.outcome = outcome
    }

    public var signedApp: SignedApp? { if case .succeeded(let app) = outcome { app } else { nil } }
}

public struct SignedApp: Codable, Hashable, Sendable {
    public let metadata: AppMetadata
    public let verification: VerificationReport
    public let removedEntitlements: [String: [String]]

    public init(_ result: SigningResult) {
        metadata = result.metadata
        verification = result.verification
        removedEntitlements = result.removedEntitlements
    }
}

/// The source an app was downloaded from.
public struct AppOrigin: Codable, Hashable, Sendable {
    public let sourceURL: URL
    public let sourceName: String

    public init(sourceURL: URL, sourceName: String) {
        self.sourceURL = sourceURL
        self.sourceName = sourceName
    }
}

public struct LibraryApp: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    /// Facts from the original IPA, before any signing option changed them.
    public let metadata: AppMetadata
    public let nested: [NestedBundle]
    public let isEncrypted: Bool
    public let archiveSize: Int64
    public let digest: String
    public let importedAt: Date
    public let origin: AppOrigin?
    /// Newest first.
    public internal(set) var history: [SigningRecord] = []

    /// The configuration of the last successful signing, or of the last attempt.
    public var lastConfiguration: SigningConfiguration? {
        (history.first { $0.signedApp != nil } ?? history.first)?.configuration
    }
}
