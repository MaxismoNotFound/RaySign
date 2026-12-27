import Foundation

public enum ProfileError: LocalizedError, Equatable {
    case notAProfile
    case invalidSignature
    case missingField(String)

    public var errorDescription: String? {
        switch self {
        case .notAProfile: "This isn't a valid provisioning profile."
        case .invalidSignature: "The provisioning profile was modified after it was issued."
        case .missingField(let name): "The provisioning profile has no \(name)."
        }
    }
}

public struct ProvisioningProfile: Sendable, Hashable, Identifiable {
    public enum Distribution: String, Codable, Sendable { case development, adHoc, enterprise, appStore }

    /// The profile's UUID as issued by Apple.
    public let id: String
    public let name: String
    public let appIDName: String?
    /// Full application identifier including the prefix, for example `ABCDE12345.com.example.*`.
    public let applicationIdentifier: String
    public let teamIdentifier: String
    public let teamName: String?
    public let createdAt: Date?
    public let expiresAt: Date
    public let platforms: [String]
    public let deviceCount: Int
    public let distribution: Distribution
    public let certificateFingerprints: [String]
    public let isAppleSigned: Bool
    /// Apps signed with this profile ask Apple's PPQ service for permission when they open.
    public let hasPPQCheck: Bool
    /// The original file, embedded unchanged when signing.
    public let data: Data
    let entitlementsXML: Data

    public init(data: Data) throws {
        // An unsigned plist is not a profile, however plausible its contents.
        guard data.count > 64 else { throw ProfileError.notAProfile }
        guard let message = Bridge.verifyCMS(data) else {
            throw data.range(of: Data("<plist".utf8)) == nil ? ProfileError.notAProfile : ProfileError.invalidSignature
        }
        guard let plist = try? PropertyListFile.decode(message.content).0 else { throw ProfileError.notAProfile }

        func require<T>(_ key: String, _ label: String) throws -> T {
            guard let value = plist[key] as? T else { throw ProfileError.missingField(label) }
            return value
        }
        let entitlements: PropertyList = try require("Entitlements", "entitlements")
        guard let identifier = entitlements["application-identifier"] as? String, identifier.contains(".") else {
            throw ProfileError.missingField("application identifier")
        }
        let teams: [String] = try require("TeamIdentifier", "team identifier")
        guard let team = teams.first, !team.isEmpty else { throw ProfileError.missingField("team identifier") }

        id = try require("UUID", "identifier")
        name = try require("Name", "name")
        appIDName = plist["AppIDName"] as? String
        applicationIdentifier = identifier
        teamIdentifier = team
        teamName = plist["TeamName"] as? String
        createdAt = plist["CreationDate"] as? Date
        expiresAt = try require("ExpirationDate", "expiration date")
        platforms = plist["Platform"] as? [String] ?? []
        let devices = plist["ProvisionedDevices"] as? [String]
        deviceCount = devices?.count ?? 0
        if plist["ProvisionsAllDevices"] as? Bool == true {
            distribution = .enterprise
        } else if devices == nil {
            distribution = .appStore
        } else {
            distribution = entitlements["get-task-allow"] as? Bool == true ? .development : .adHoc
        }
        certificateFingerprints = (plist["DeveloperCertificates"] as? [Data] ?? []).map(\.sha256Hex)
        isAppleSigned = message.isAppleTrusted
        hasPPQCheck = plist["PPQCheck"] as? Bool ?? false
        self.data = data
        entitlementsXML = try PropertyListFile.xml(entitlements)
    }

    var entitlements: PropertyList { (try? PropertyListFile.decode(entitlementsXML).0) ?? [:] }

    /// The part before the first dot, normally the team identifier.
    public var applicationIdentifierPrefix: String { String(applicationIdentifier.prefix { $0 != "." }) }
    /// The bundle identifier or wildcard this profile allows.
    public var bundleIdentifierPattern: String { String(applicationIdentifier.dropFirst(applicationIdentifierPrefix.count + 1)) }
    public var isWildcard: Bool { bundleIdentifierPattern.hasSuffix("*") }

    /// Apple's free accounts get profiles for seven days, paid ones and enterprises for about a year.
    public var isPaid: Bool { createdAt.map { expiresAt.timeIntervalSince($0) > 8 * 86_400 } ?? false }
    /// Paid certificates ignore PPQ Protection.
    public var usesPPQProtection: Bool { hasPPQCheck && !isPaid }

    public func isExpired(at date: Date = Date()) -> Bool { date >= expiresAt }

    public func covers(bundleIdentifier: String) -> Bool {
        let pattern = bundleIdentifierPattern
        guard pattern.hasSuffix("*") else { return pattern == bundleIdentifier }
        return bundleIdentifier.hasPrefix(pattern.dropLast()) && bundleIdentifier.count >= pattern.count
    }

    /// `identifier` when this profile covers it, otherwise the closest one that it does cover.
    public func permittedIdentifier(for identifier: String) -> String {
        if covers(bundleIdentifier: identifier) { return identifier }
        // Keeping the whole identifier keeps apps apart: with equal ones, iOS replaces one app with the other.
        return isWildcard ? bundleIdentifierPattern.dropLast() + identifier : bundleIdentifierPattern
    }

    public func contains(certificateFingerprint: String) -> Bool { certificateFingerprints.contains(certificateFingerprint) }

    /// Entitlements in readable form, sorted by key.
    public var entitlementDescriptions: [(key: String, value: String)] { EntitlementFormatter.describe(entitlements) }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.data == rhs.data }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public enum EntitlementFormatter {
    static func describe(_ entitlements: PropertyList) -> [(key: String, value: String)] {
        entitlements.keys.sorted().map { ($0, text(entitlements[$0])) }
    }

    private static func text(_ value: Any?) -> String {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): number.boolValue ? "Yes" : "No"
        case let list as [Any]: list.map(text).joined(separator: "\n")
        case let dictionary as PropertyList: describe(dictionary).map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        case let value?: "\(value)"
        case nil: ""
        }
    }
}
