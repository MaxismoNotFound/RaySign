import Foundation

enum ProfileSelector {
    /// The user's choice wins. Otherwise the most specific valid profile that includes the certificate.
    static func profile(
        for bundleIdentifier: String, selected: ProvisioningProfile, others: [ProvisioningProfile],
        certificateFingerprint: String, at date: Date = Date()
    ) -> ProvisioningProfile? {
        if selected.covers(bundleIdentifier: bundleIdentifier) { return selected }
        return others
            .filter {
                $0.covers(bundleIdentifier: bundleIdentifier) && $0.contains(certificateFingerprint: certificateFingerprint)
                    && !$0.isExpired(at: date) && $0.teamIdentifier == selected.teamIdentifier
            }
            .max { rank($0) < rank($1) }
    }

    private static func rank(_ profile: ProvisioningProfile) -> (Int, Int, Date) {
        (profile.isWildcard ? 0 : 1, profile.bundleIdentifierPattern.count, profile.expiresAt)
    }
}
