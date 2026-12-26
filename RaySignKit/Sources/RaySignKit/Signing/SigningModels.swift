import Foundation

public struct SigningOptions: Codable, Hashable, Sendable {
    /// Nil keeps the app's own value.
    public var bundleIdentifier: String?
    public var displayName: String?
    public var version: String?
    public var minimumOSVersion: String?
    public var removesExtensions = false
    public var removesWatchApp = false
    public var removesDeviceRestrictions = false
    public var enablesFileSharing = false
    public var entitlements = EntitlementsMode.matchApp
    public var compression = CompressionLevel.balanced

    public init() {}

    public static func isValidBundleIdentifier(_ value: String) -> Bool {
        value.utf8.count <= 155
            && value.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
    }

    public static func isValidVersion(_ value: String) -> Bool {
        value.range(of: #"^[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) != nil
    }
}

public enum SigningError: LocalizedError, Equatable {
    case incompatible([String])
    case noApplication
    case multipleApplications
    case invalidInfoPlist(String)
    case missingExecutable(String)
    case noProfile(bundleIdentifier: String)
    case signingFailed(file: String, reason: String)
    case verificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .incompatible(let reasons): reasons.joined(separator: "\n")
        case .noApplication: "The archive doesn't contain an iOS app."
        case .multipleApplications: "The archive contains more than one app."
        case .invalidInfoPlist(let path): "The app's information file is missing or damaged: \(path)"
        case .missingExecutable(let path): "The app's executable is missing: \(path)"
        case .noProfile(let identifier):
            "No provisioning profile covers \(identifier). Import a matching profile, or remove app extensions in the signing options."
        case .signingFailed(let file, let reason): "\(file) couldn't be signed. \(reason)"
        case .verificationFailed(let reason): "The signed app failed verification, so it wasn't saved. \(reason)"
        }
    }
}

public struct SigningProgress: Sendable, Equatable {
    public enum Phase: Int, CaseIterable, Sendable, Comparable {
        case preparing, extracting, modifying, signing, verifying, packaging, checking
        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public let phase: Phase
    /// Overall progress from 0 to 1, measured in bytes processed within each phase.
    public let fraction: Double
    public let detail: String?
}

public struct SigningRequest: Sendable {
    public var ipa: URL
    public var identity: SigningIdentity
    public var profile: ProvisioningProfile
    /// Other profiles that may be used for app extensions.
    public var additionalProfiles: [ProvisioningProfile]
    public var options: SigningOptions
    public var output: URL
    /// Only tests turn this off, to sign with certificates that Apple did not issue.
    @_spi(Testing) public var requiresAppleTrust = true

    public init(
        ipa: URL, identity: SigningIdentity, profile: ProvisioningProfile,
        additionalProfiles: [ProvisioningProfile] = [], options: SigningOptions, output: URL
    ) {
        self.ipa = ipa
        self.identity = identity
        self.profile = profile
        self.additionalProfiles = additionalProfiles
        self.options = options
        self.output = output
    }
}

public struct SigningResult: Sendable {
    public let output: URL
    public let metadata: AppMetadata
    public let verification: VerificationReport
    /// Entitlements the app asked for that the profiles don't grant, by bundle identifier.
    public let removedEntitlements: [String: [String]]
}

public struct VerificationReport: Codable, Hashable, Sendable {
    public var binaries = 0
    public var bundles = 0
    public var sealedFiles = 0

    public init() {}
}
