import Foundation

public enum EntitlementsMode: String, Codable, CaseIterable, Sendable {
    /// Keep what the app was built with, limited to what the profile grants.
    case matchApp
    /// Give the app everything the profile grants.
    case fullProfile
}

struct ResolvedEntitlements {
    let xml: Data
    /// Entitlements the app was built with that the profile does not grant.
    let removed: [String]
}

/// Works out the entitlements for one executable bundle. iOS refuses to launch an app that claims
/// anything its profile does not grant, so the result is always a subset of the profile.
enum EntitlementsResolver {
    static func resolve(
        original: PropertyList?, profile: ProvisioningProfile, bundleIdentifier: String, mode: EntitlementsMode
    ) throws -> ResolvedEntitlements {
        let granted = profile.entitlements
        let prefix = profile.applicationIdentifierPrefix
        let applicationIdentifier = "\(prefix).\(profile.permittedIdentifier(for: bundleIdentifier))"
        var result: PropertyList = [:]
        var removed: [String] = []

        switch mode {
        case .fullProfile:
            for (key, value) in granted { result[key] = concrete(value, key: key, applicationIdentifier: applicationIdentifier, granted: granted) }
        case .matchApp:
            for (key, value) in original ?? [:] where !managedKeys.contains(key) {
                let candidate = key == "keychain-access-groups" ? replacePrefix(value, with: prefix) : value
                if let grant = granted[key], let allowed = intersect(candidate, grant) {
                    result[key] = allowed
                } else if !isDisabled(value) {
                    removed.append(key)
                }
            }
        }

        result["application-identifier"] = applicationIdentifier
        result["com.apple.developer.team-identifier"] = granted["com.apple.developer.team-identifier"] ?? profile.teamIdentifier
        if let debugging = granted["get-task-allow"] { result["get-task-allow"] = debugging }

        // The first group is where the app's own Keychain items go.
        if let patterns = granted["keychain-access-groups"] as? [String],
           patterns.contains(where: { matches(applicationIdentifier, pattern: $0) }) {
            let others = (result["keychain-access-groups"] as? [String] ?? []).filter { $0 != applicationIdentifier }
            result["keychain-access-groups"] = [applicationIdentifier] + others
        }
        return ResolvedEntitlements(xml: try PropertyListFile.xml(result), removed: removed.sorted())
    }

    /// True when `claimed` asks for nothing beyond the profile. Used to double-check a finished signature.
    static func isAllowed(_ claimed: PropertyList, by profile: ProvisioningProfile) -> Bool {
        let granted = profile.entitlements
        return claimed.allSatisfy { key, value in
            if key == "com.apple.developer.team-identifier", granted[key] == nil { return value as? String == profile.teamIdentifier }
            guard let grant = granted[key], let allowed = intersect(value, grant) else { return isDisabled(value) }
            return (allowed as AnyObject).isEqual(value)
        }
    }

    private static let managedKeys: Set<String> = [
        "application-identifier", "com.apple.developer.team-identifier", "get-task-allow"
    ]

    private static func isDisabled(_ value: Any) -> Bool {
        if let flag = value as? Bool { return !flag }
        if let list = value as? [Any] { return list.isEmpty }
        return false
    }

    private static func matches(_ value: String, pattern: String) -> Bool {
        pattern.hasSuffix("*") ? value.hasPrefix(pattern.dropLast()) : value == pattern
    }

    private static func intersect(_ requested: Any, _ grant: Any) -> Any? {
        let patterns = grant as? [String] ?? (grant as? String).map { [$0] }
        if let list = requested as? [String], let patterns {
            let kept = list.filter { value in patterns.contains { matches(value, pattern: $0) } }
            return kept.isEmpty ? nil : kept
        }
        if let value = requested as? String, let patterns {
            return patterns.contains { matches(value, pattern: $0) } ? value : nil
        }
        // Booleans, numbers and nested values must match exactly; "off" is always allowed.
        if isDisabled(requested) || (requested as AnyObject).isEqual(grant) { return requested }
        return nil
    }

    private static func replacePrefix(_ value: Any, with prefix: String) -> Any {
        guard let groups = value as? [String] else { return value }
        return groups.map { group in
            guard let dot = group.firstIndex(of: "."), group.distance(from: group.startIndex, to: dot) == 10 else { return group }
            return prefix + group[dot...]
        }
    }

    /// Profiles hold patterns; signatures need concrete values. Returns nil when no value can be derived.
    private static func concrete(_ value: Any, key: String, applicationIdentifier: String, granted: PropertyList) -> Any? {
        if key == "com.apple.developer.icloud-container-environment", let choices = value as? [String] {
            let preferred = granted["get-task-allow"] as? Bool == true ? "Development" : "Production"
            return choices.contains(preferred) ? preferred : choices.first
        }
        func resolve(_ text: String) -> String? {
            guard text.hasSuffix("*") else { return text }
            return matches(applicationIdentifier, pattern: text) && text != "*" ? applicationIdentifier : nil
        }
        if let text = value as? String { return resolve(text) }
        if let list = value as? [String] {
            let values = list.compactMap(resolve)
            return values.isEmpty ? nil : values
        }
        return value
    }
}
