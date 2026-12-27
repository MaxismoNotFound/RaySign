import Foundation

/// The addresses iOS's installer needs. iOS refuses the list that describes an app (the "manifest") when it
/// comes from this device, whatever its certificate, so a public service writes it. The app itself may
/// come from this device, even over plain HTTP.
enum InstallLink {
    /// palera1n's service, which Feather uses too: https://github.com/palera1n/plistworker
    private static let service = "https://api.palera.in/genPlist"

    static func manifest(for app: AppMetadata, ipa: String) -> URL? {
        let values = [("bundleid", app.bundleIdentifier), ("name", app.name), ("version", app.version ?? app.build ?? "1"), ("fetchurl", ipa)]
        return URL(string: service + "?" + values.map { "\($0)=\(encoded($1))" }.joined(separator: "&"))
    }

    static func installer(manifest: URL) -> URL? {
        URL(string: "itms-services://?action=download-manifest&url=" + encoded(manifest.absoluteString))
    }

    /// Leaves only letters and digits, because one address is nested inside the other.
    private static func encoded(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
}
