import Foundation

/// A version number compared by meaning rather than text: 1.10 is newer than 1.9, and 2.0-beta.1 is older than 2.0.
/// Follows Semantic Versioning, and also accepts any number of components, a leading "v" and forms like "1.2b3".
public struct AppVersion: Comparable, Hashable, Sendable {
    private let numbers: [UInt64]
    private let prerelease: [Identifier]

    private enum Identifier: Comparable, Hashable {
        // Declared in order: numeric identifiers sort before text.
        case number(UInt64)
        case text(String)
    }

    /// Returns nil when the text can't be compared reliably.
    public init?(_ text: String) {
        let pattern = #/[vV]?(?<core>[0-9]+(?:\.[0-9]+)*)(?:-(?<tag>[0-9A-Za-z.\-]+)|[ .]?(?<short>(?:alpha|beta|dev|pre|rc|a|b)[ .\-]?[0-9.]*))?(?:\+[0-9A-Za-z.\-]+|\s*\([0-9A-Za-z.]+\))?/#
            .ignoresCase()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 100 else { return nil }
        let core: Substring, tag: Substring
        if trimmed.utf8.allSatisfy({ $0 == UInt8(ascii: ".") || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) {
            // Large sources list thousands of plain versions, and the pattern takes far longer for each.
            (core, tag) = (trimmed[...], "")
        } else {
            guard let match = trimmed.wholeMatch(of: pattern) else { return nil }
            (core, tag) = (match.core, match.tag ?? match.short ?? "")
        }

        var numbers: [UInt64] = []
        for part in core.split(separator: ".", omittingEmptySubsequences: false) {
            guard let number = UInt64(part) else { return nil }
            numbers.append(number)
        }
        while numbers.count > 1, numbers.last == 0 { numbers.removeLast() }
        self.numbers = numbers
        prerelease = Self.identifiers(tag)
    }

    /// Splits "beta12" and "beta.12" alike, so beta 10 sorts after beta 9.
    private static func identifiers(_ tag: Substring) -> [Identifier] {
        tag.lowercased().matches(of: #/[0-9]+|[a-z]+/#).map { match in
            if let number = UInt64(match.output) { return .number(number) }
            switch match.output {
            case "a": return .text("alpha")
            case "b": return .text("beta")
            default: return .text(String(match.output))
            }
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<max(lhs.numbers.count, rhs.numbers.count) {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right { return left < right }
        }
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty { return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty }
        return lhs.prerelease.lexicographicallyPrecedes(rhs.prerelease)
    }
}
