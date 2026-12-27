import Foundation

public enum SourceError: LocalizedError, Equatable {
    case invalidURL(String)
    case insecureURL
    case alreadyAdded(String)
    case offline
    case unreachable(String)
    case badStatus(Int)
    case notJSON
    case notASource(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let text): "This isn't a valid source address: \(text.prefix(120))"
        case .insecureURL: "Sources must use a secure address that starts with https."
        case .alreadyAdded(let name): "\(name) is already in your sources."
        case .offline: "You're offline. Connect to the internet and try again."
        case .unreachable(let reason): "The server couldn't be reached. \(reason)"
        case .badStatus(404): "The server has no source at this address (error 404)."
        case .badStatus(let code): "The server answered with error \(code)."
        case .notJSON: "The server didn't return a source file. Check the address."
        case .notASource(let reason): "This file isn't a valid AltStore source: \(reason)."
        }
    }
}

/// Reads the AltStore source format, including the older single-version layout. Broken entries are
/// skipped and reported, so one bad app doesn't hide the others.
public enum SourceParser {
    public static func parse(_ data: Data) throws -> SourceCatalog {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) else { throw SourceError.notJSON }
        guard let root = object as? [String: Any] else { throw SourceError.notASource("it has no top-level object") }
        guard let name = text(root["name"], limit: 200) else { throw SourceError.notASource("it has no name") }
        guard let list = root["apps"] as? [Any] else { throw SourceError.notASource("it has no app list") }

        var issues: [String] = []
        var apps: [SourceApp] = []
        var seen = Set<String>()
        for (index, value) in list.enumerated() {
            guard let app = app(value, position: index + 1, issues: &issues) else { continue }
            guard seen.insert(app.bundleIdentifier).inserted else {
                issues.append("\(app.name): \(app.bundleIdentifier) is listed more than once. Only the first entry is shown.")
                continue
            }
            apps.append(app)
        }
        return SourceCatalog(
            name: name, subtitle: text(root["subtitle"], limit: 500), summary: text(root["description"]),
            iconURL: secureURL(root["iconURL"]), website: secureURL(root["website"]),
            tintColor: text(root["tintColor"], limit: 9),
            featured: (root["featuredApps"] as? [String] ?? []).filter(seen.contains),
            apps: apps, news: (root["news"] as? [Any] ?? []).compactMap(news), issues: issues
        )
    }

    private static func app(_ value: Any, position: Int, issues: inout [String]) -> SourceApp? {
        guard let object = value as? [String: Any] else {
            issues.append("App \(position) isn't an object and was skipped.")
            return nil
        }
        let name = text(object["name"], limit: 200)
        guard let identifier = text(object["bundleIdentifier"], limit: 255) else {
            issues.append("\(name ?? "App \(position)") has no bundle identifier and was skipped.")
            return nil
        }
        var versions: [SourceVersion] = []
        if let list = object["versions"] as? [Any] {
            for value in list {
                if let entry = value as? [String: Any], let version = version(entry, dateKey: "date", notesKey: "localizedDescription") {
                    versions.append(version)
                } else {
                    issues.append("\(name ?? identifier): a version without a version number was skipped.")
                }
            }
        }
        if versions.isEmpty, let version = version(object, dateKey: "versionDate", notesKey: "versionDescription") { versions = [version] }
        if versions.isEmpty { issues.append("\(name ?? identifier) lists no versions.") }

        let permissions = object["appPermissions"] as? [String: Any]
        return SourceApp(
            bundleIdentifier: identifier, name: name ?? identifier,
            developer: text(object["developerName"], limit: 200), subtitle: text(object["subtitle"], limit: 500),
            summary: text(object["localizedDescription"]), iconURL: secureURL(object["iconURL"]),
            tintColor: text(object["tintColor"], limit: 9), category: text(object["category"], limit: 50),
            screenshots: screenshots(object["screenshots"] ?? object["screenshotURLs"]), versions: versions,
            entitlements: entitlements(permissions?["entitlements"]), privacy: privacy(permissions?["privacy"])
        )
    }

    private static func version(_ object: [String: Any], dateKey: String, notesKey: String) -> SourceVersion? {
        guard let version = text(object["version"], limit: 100) else { return nil }
        return SourceVersion(
            version: version, build: text(object["buildVersion"], limit: 100), date: date(object[dateKey]),
            notes: text(object[notesKey]), downloadURL: secureURL(object["downloadURL"]),
            size: (object["size"] as? NSNumber)?.int64Value,
            minimumOSVersion: text(object["minOSVersion"], limit: 20), maximumOSVersion: text(object["maxOSVersion"], limit: 20)
        )
    }

    private static func news(_ value: Any) -> SourceNews? {
        guard let object = value as? [String: Any], let title = text(object["title"], limit: 300) else { return nil }
        return SourceNews(
            id: text(object["identifier"], limit: 255) ?? title, title: title, caption: text(object["caption"]),
            date: date(object["date"]), url: secureURL(object["url"]), appID: text(object["appID"], limit: 255)
        )
    }

    /// Accepts a list of addresses, a list of objects, or lists grouped by device.
    private static func screenshots(_ value: Any?) -> [URL] {
        if let groups = value as? [String: Any] { return screenshots(groups["iphone"] ?? groups["ipad"]) }
        return (value as? [Any] ?? []).prefix(30).compactMap { secureURL(($0 as? [String: Any])?["imageURL"] ?? $0) }
    }

    /// Older sources use objects with a `name`.
    private static func entitlements(_ value: Any?) -> [String] {
        (value as? [Any] ?? []).compactMap { text(($0 as? [String: Any])?["name"] ?? $0, limit: 200) }
    }

    private static func privacy(_ value: Any?) -> [String: String] {
        if let permissions = value as? [String: Any] { return permissions.compactMapValues { text($0) } }
        var result: [String: String] = [:]
        for case let entry as [String: Any] in value as? [Any] ?? [] {
            if let name = text(entry["name"], limit: 200) { result[name] = text(entry["usageDescription"]) ?? "" }
        }
        return result
    }

    // MARK: Values

    /// Trims, limits and cleans untrusted text. Numbers are accepted because some sources write versions that way.
    private static func text(_ value: Any?, limit: Int = 20_000) -> String? {
        let raw: String
        switch value {
        case let string as String: raw = string
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): raw = number.stringValue
        default: return nil
        }
        let cleaned = withoutHidden(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return nil }
        return cleaned.utf8.count <= limit ? cleaned : String(cleaned.prefix(limit))
    }

    private static func withoutHidden(_ text: String) -> String {
        // Characters outside of ASCII are only hidden after this first byte. Most text has nothing to remove.
        guard text.utf8.contains(where: { $0 == 0xE2 || $0 == 127 || ($0 < 32 && $0 != 9 && $0 != 10) }) else { return text }
        // Direction overrides could disguise a name or an address.
        let hidden: ClosedRange<UInt32> = 0x202A...0x202E, isolates: ClosedRange<UInt32> = 0x2066...0x2069
        return String(String.UnicodeScalarView(text.unicodeScalars.filter {
            !hidden.contains($0.value) && !isolates.contains($0.value) && ($0.value >= 32 || $0 == "\n" || $0 == "\t") && $0.value != 127
        }))
    }

    private static func secureURL(_ value: Any?) -> URL? {
        guard let text = text(value, limit: 4096), let url = URL(string: text),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    static func date(_ value: Any?) -> Date? {
        guard let text = text(value, limit: 40) else { return nil }
        // Several sources can be read at once.
        return dateLock.withLock {
            seconds.date(from: text) ?? fractions.date(from: text) ?? day.date(from: String(text.prefix(10)))
        }
    }

    // Kept, because a source can hold thousands of dates and creating a formatter is slow.
    private static let dateLock = NSLock()
    nonisolated(unsafe) private static let seconds = formatter([.withInternetDateTime])
    nonisolated(unsafe) private static let fractions = formatter([.withInternetDateTime, .withFractionalSeconds])
    nonisolated(unsafe) private static let day = formatter([.withFullDate])

    private static func formatter(_ options: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = options
        return formatter
    }
}
