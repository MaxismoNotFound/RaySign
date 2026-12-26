import Foundation

public enum SourceAddress {
    /// Cleans up what the user typed or pasted: a web address, or an `altstore://source?url=` link.
    public static func normalize(_ input: String) throws -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = URLComponents(string: text), let scheme = link.scheme?.lowercased(), !["http", "https"].contains(scheme),
           link.host?.lowercased() == "source", let target = link.queryItems?.first(where: { $0.name == "url" })?.value {
            text = target
        }
        if !text.contains("://") { text = "https://" + text }
        guard text.utf8.count <= 4096, var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".")
        else { throw SourceError.invalidURL(input) }
        guard scheme == "https" else {
            throw scheme == "http" ? SourceError.insecureURL : SourceError.invalidURL(input)
        }
        // Credentials in an address would be stored and shown in the open.
        guard parts.user == nil, parts.password == nil else { throw SourceError.invalidURL(host) }
        parts.scheme = scheme
        parts.host = host
        parts.fragment = nil
        if parts.port == 443 { parts.port = nil }
        if parts.path == "/" { parts.path = "" }
        guard let url = parts.url else { throw SourceError.invalidURL(input) }
        return url
    }

    /// Splits pasted text into addresses, one per line or separated by spaces or commas.
    public static func split(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",")))
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
