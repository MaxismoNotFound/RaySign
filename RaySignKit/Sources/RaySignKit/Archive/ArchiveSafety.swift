import Foundation

public enum ArchiveError: LocalizedError, Equatable {
    case unreadable
    case unsafePath(String)
    case symbolicLink(String)
    case encrypted(String)
    case unsupportedCompression(String)
    case tooManyEntries
    case tooLarge
    case duplicateEntry(String)
    case corrupted(String)
    case missingEntry(String)
    case notEnoughSpace(required: Int64)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable: "This file isn't a readable IPA archive."
        case .unsafePath(let path): "The archive contains an unsafe path: \(path.prefix(120))"
        case .symbolicLink(let path): "The archive contains a symbolic link, which RaySign doesn't extract: \(path)"
        case .encrypted(let path): "The archive is password protected: \(path)"
        case .unsupportedCompression(let path): "The archive uses an unsupported compression method: \(path)"
        case .tooManyEntries: "The archive contains too many files."
        case .tooLarge: "The archive expands to an unreasonable size and was rejected."
        case .duplicateEntry(let path): "The archive contains the same file twice: \(path)"
        case .corrupted(let path): "The archive is damaged: \(path)"
        case .missingEntry(let path): "The archive is missing \(path)."
        case .notEnoughSpace(let required):
            "There isn't enough free space. About \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)) is needed."
        case .writeFailed(let path): "Couldn't write \(path) to the archive."
        }
    }
}

/// Limits that stop archive bombs before anything is written to disk.
public struct ArchiveLimits: Sendable {
    public var maximumEntries = 250_000
    public var maximumTotalBytes: UInt64 = 12 << 30
    /// Archives expanding beyond `ratioThreshold` bytes must not exceed this overall compression ratio.
    public var maximumRatio: UInt64 = 100
    public var ratioThreshold: UInt64 = 1 << 30

    public init() {}
}

public enum ArchivePath {
    /// Returns the path without a trailing slash, or throws when it could leave the extraction folder.
    public static func validate(_ raw: String) throws -> String {
        var path = raw
        if path.hasSuffix("/") { path.removeLast() }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty,
              path.utf8.count <= 1024,
              !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || $0 == "\\" }),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 })
        else { throw ArchiveError.unsafePath(raw) }
        return path
    }

    /// For names taken from an Info.plist, such as CFBundleExecutable.
    public static func isPlainFileName(_ name: String) -> Bool {
        !name.contains("/") && (try? validate(name)) != nil
    }
}
