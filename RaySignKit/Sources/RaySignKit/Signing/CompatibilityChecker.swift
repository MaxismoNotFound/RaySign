import Foundation

public struct CompatibilityIssue: Hashable, Sendable, Identifiable {
    public enum Severity: Int, Sendable, Comparable {
        case note, warning, error
        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public enum Code: String, Sendable {
        case encrypted, invalidOption
        case certificateExpired, certificateNotYetValid, certificateExpiringSoon, certificateUnusable
        case profileExpired, profileExpiringSoon, profileUntrusted, profilePlatform, profileDistribution
        case certificateNotInProfile, teamMismatch, identifierNotCovered, nestedNotCovered
    }

    public let code: Code
    public let severity: Severity
    public let message: String
    public var id: String { code.rawValue + message }
}

/// What the checker needs to know about an app, whether it was just inspected or is in the library.
public protocol AppFacts {
    var metadata: AppMetadata { get }
    var nested: [NestedBundle] { get }
    var isEncrypted: Bool { get }
}

extension IPAInspection: AppFacts {}
extension LibraryApp: AppFacts {}

/// Finds everything that would stop an app from being signed or launched, before any work starts.
public enum CompatibilityChecker {
    public static func check(
        app: some AppFacts, certificate: CertificateSummary, profile: ProvisioningProfile,
        additionalProfiles: [ProvisioningProfile] = [], options: SigningOptions, at date: Date = Date()
    ) -> [CompatibilityIssue] {
        check(app: app, certificate: certificate, profile: profile, additionalProfiles: additionalProfiles,
              options: options, at: date, requiresAppleTrust: true)
    }

    @_spi(Testing) public static func check(
        app: some AppFacts, certificate: CertificateSummary, profile: ProvisioningProfile,
        additionalProfiles: [ProvisioningProfile], options: SigningOptions, at date: Date, requiresAppleTrust: Bool
    ) -> [CompatibilityIssue] {
        var issues: [CompatibilityIssue] = []
        func add(_ code: CompatibilityIssue.Code, _ severity: CompatibilityIssue.Severity, _ message: String) {
            issues.append(CompatibilityIssue(code: code, severity: severity, message: message))
        }

        if app.isEncrypted { add(.encrypted, .error, MachOError.encrypted.errorDescription ?? "") }
        for problem in options.problems { add(.invalidOption, .error, problem) }

        if !certificate.allowsCodeSigning {
            add(.certificateUnusable, .error, "This certificate can't be used to sign code.")
        } else if requiresAppleTrust, !certificate.isAppleIssued {
            add(.certificateUnusable, .error, "Apple didn't issue this certificate, so iOS won't accept apps signed with it.")
        }
        if date >= certificate.validUntil {
            add(.certificateExpired, .error, "The certificate has expired.")
        } else if date < certificate.validFrom {
            add(.certificateNotYetValid, .error, "The certificate isn't valid yet. Check the date on this device.")
        } else if certificate.validUntil.timeIntervalSince(date) < 30 * 86_400 {
            add(.certificateExpiringSoon, .warning, "The certificate expires soon. The app stops opening when it does.")
        }

        if profile.isExpired(at: date) {
            add(.profileExpired, .error, "The provisioning profile has expired.")
        } else if profile.expiresAt.timeIntervalSince(date) < 7 * 86_400 {
            add(.profileExpiringSoon, .warning, "The provisioning profile expires within a week. The app stops opening when it does.")
        }
        if requiresAppleTrust, !profile.isAppleSigned {
            add(.profileUntrusted, .error, "Apple didn't issue this provisioning profile.")
        }
        if !profile.platforms.isEmpty, !profile.platforms.contains("iOS") {
            add(.profilePlatform, .error, "The provisioning profile is for \(profile.platforms.formatted()), not iOS.")
        }
        if !profile.contains(certificateFingerprint: certificate.fingerprint) {
            add(.certificateNotInProfile, .error, "The provisioning profile doesn't include this certificate.")
        }
        if let team = certificate.teamIdentifier, team != profile.teamIdentifier {
            add(.teamMismatch, .error, "The certificate belongs to team \(team), and the profile to team \(profile.teamIdentifier).")
        }

        let identifier = options.bundleIdentifier ?? app.metadata.bundleIdentifier
        if !profile.covers(bundleIdentifier: identifier) {
            add(.identifierNotCovered, .error,
                "The profile allows \(profile.bundleIdentifierPattern), but the app is \(identifier). Change the bundle identifier or choose another profile.")
        }
        for bundle in app.nested where bundle.needsProfile && !bundle.isRemoved(by: options) {
            let nested = AppBundleEditor.renamed(bundle.bundleIdentifier, from: app.metadata.bundleIdentifier, to: identifier)
                ?? bundle.bundleIdentifier
            if ProfileSelector.profile(for: nested, selected: profile, others: additionalProfiles,
                                       certificateFingerprint: certificate.fingerprint, at: date) == nil {
                add(.nestedNotCovered, .error, "\(bundle.name): " + (SigningError.noProfile(bundleIdentifier: nested).errorDescription ?? ""))
            }
        }

        switch profile.distribution {
        case .appStore:
            add(.profileDistribution, .warning, "This is an App Store profile. Apps signed with it can't be installed directly on a device.")
        case .development, .adHoc:
            add(.profileDistribution, .note, "The app will only open on devices registered in this profile (\(profile.deviceCount)).")
        case .enterprise:
            break
        }
        return issues.sorted { $0.severity > $1.severity }
    }
}

extension SigningOptions {
    /// Problems with values the user typed.
    public var problems: [String] {
        var result: [String] = []
        if let bundleIdentifier, !Self.isValidBundleIdentifier(bundleIdentifier) {
            result.append("The bundle identifier can only contain letters, numbers, hyphens and dots, for example com.example.app.")
        }
        if let displayName, displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || displayName.count > 100 {
            result.append("The display name must have between 1 and 100 characters.")
        }
        if let version, !Self.isValidVersion(version) { result.append("The version must look like 1.2.3.") }
        if let minimumOSVersion, !Self.isValidVersion(minimumOSVersion) { result.append("The minimum iOS version must look like 17.0.") }
        return result
    }
}
