import Foundation

public struct SigningOptions: Codable, Hashable, Sendable {
    /// Nil lets `identifier(for:profile:)` decide.
    public var bundleIdentifier: String?
    /// Below, nil keeps the app's own value.
    public var displayName: String?
    public var version: String?
    public var minimumOSVersion: String?
    public var removesExtensions = false
    public var removesWatchApp = false
    public var removesDeviceRestrictions = false
    public var enablesFileSharing = false
    public var entitlements = EntitlementsMode.matchApp
    public var compression = CompressionLevel.balanced
    /// PPQ Protection: added to the identifier when `usesPPQProtection` is true for the profile. Nil turns it off.
    public var ppqSuffix: String?
    /// Names of the libraries in `DylibManager` that the app loads.
    public var dylibs: [String]?

    /// Off applies the options and leaves the signing to another tool.
    public var signs = true
    public var injectionPath = InjectionPath.executable
    public var injectionFolder = InjectionFolder.frameworks
    /// Whether the app's extensions load the libraries too.
    public var injectsIntoExtensions = false
    public var enablesITunesSharing = false
    public var enablesProMotion = false
    public var enablesGameMode = false
    public var requiresFullScreen = false
    public var removesURLSchemes = false
    /// Leaves the provisioning profile out of the app.
    public var removesProfile = false
    /// Whether `displayName` also replaces the names the app has for single languages.
    public var renamesLocalizations = true
    /// Whether dylibs made for Substrate get the framework in `SigningRequest.substrate`.
    public var replacesSubstrate = true
    public var enablesLiquidGlass = false

    /// How the app's binary names a library that it loads.
    public enum InjectionPath: String, Codable, CaseIterable, Sendable {
        case executable = "@executable_path"
        case rpath = "@rpath"
    }

    /// Where in the app the libraries go.
    public enum InjectionFolder: String, Codable, CaseIterable, Sendable {
        case frameworks = "/Frameworks/"
        case root = "/"
    }

    public init() {}

    /// Options that were saved before a field existed keep its default. Without this, the whole library would become unreadable.
    public init(from decoder: any Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws {
            if let found = try saved.decodeIfPresent(T.self, forKey: key) { value = found }
        }
        try read(.bundleIdentifier, &bundleIdentifier)
        try read(.displayName, &displayName)
        try read(.version, &version)
        try read(.minimumOSVersion, &minimumOSVersion)
        try read(.removesExtensions, &removesExtensions)
        try read(.removesWatchApp, &removesWatchApp)
        try read(.removesDeviceRestrictions, &removesDeviceRestrictions)
        try read(.enablesFileSharing, &enablesFileSharing)
        try read(.entitlements, &entitlements)
        try read(.compression, &compression)
        try read(.ppqSuffix, &ppqSuffix)
        try read(.dylibs, &dylibs)
        try read(.signs, &signs)
        try read(.injectionPath, &injectionPath)
        try read(.injectionFolder, &injectionFolder)
        try read(.injectsIntoExtensions, &injectsIntoExtensions)
        try read(.enablesITunesSharing, &enablesITunesSharing)
        try read(.enablesProMotion, &enablesProMotion)
        try read(.enablesGameMode, &enablesGameMode)
        try read(.requiresFullScreen, &requiresFullScreen)
        try read(.removesURLSchemes, &removesURLSchemes)
        try read(.removesProfile, &removesProfile)
        try read(.renamesLocalizations, &renamesLocalizations)
        try read(.replacesSubstrate, &replacesSubstrate)
        try read(.enablesLiquidGlass, &enablesLiquidGlass)
    }

    /// The identifier the signed app gets. One that the user typed is never changed.
    public func identifier(for original: String, profile: ProvisioningProfile) -> String {
        if let bundleIdentifier { return bundleIdentifier }
        // Only a signature ties the app to the profile.
        guard signs else { return original }
        let permitted = profile.permittedIdentifier(for: original)
        if let ppqSuffix, profile.usesPPQProtection { return profile.isWildcard ? "\(permitted).\(ppqSuffix)" : permitted }
        // Under a profile for one other identifier, apps keep their own, as in Feather: some close under another one,
        // for example because a license inside them is made for it.
        return profile.isWildcard ? permitted : original
    }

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
    case signingFailed(file: String, reason: String)
    case verificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .incompatible(let reasons): reasons.joined(separator: "\n")
        case .noApplication: "The archive doesn't contain an iOS app."
        case .multipleApplications: "The archive contains more than one app."
        case .invalidInfoPlist(let path): "The app's information file is missing or damaged: \(path)"
        case .missingExecutable(let path): "The app's executable is missing: \(path)"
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
    /// The files behind `options.dylibs`.
    public var dylibs: [URL]
    /// The framework that dylibs made for Substrate get.
    public var substrate: URL?
    public var output: URL
    /// Only tests turn this off, to sign with certificates that Apple did not issue.
    @_spi(Testing) public var requiresAppleTrust = true

    public init(
        ipa: URL, identity: SigningIdentity, profile: ProvisioningProfile,
        additionalProfiles: [ProvisioningProfile] = [], options: SigningOptions, dylibs: [URL] = [], substrate: URL? = nil, output: URL
    ) {
        self.ipa = ipa
        self.identity = identity
        self.profile = profile
        self.additionalProfiles = additionalProfiles
        self.options = options
        self.dylibs = dylibs
        self.substrate = substrate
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
