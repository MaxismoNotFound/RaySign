import Foundation

public enum PersistenceError: LocalizedError, Equatable {
    /// The unreadable file was kept under a new name.
    case unreadable(file: String, keptAs: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let file, let kept):
            "\(file) couldn't be read, so RaySign started a new one. The old file was kept as \(kept)."
        }
    }
}

/// One JSON file with a format version. Writes are atomic, and unreadable files are never overwritten.
public struct VersionedFile<Value: Codable> {
    private struct Envelope: Codable {
        let version: Int
        let value: Value
    }
    private struct Header: Decodable { let version: Int }

    public let url: URL
    private let version = 1

    public init(url: URL) { self.url = url }

    /// Returns nil when nothing was saved yet.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        if let header = try? decoder.decode(Header.self, from: data), header.version == version,
           let envelope = try? decoder.decode(Envelope.self, from: data) {
            return envelope.value
        }
        let kept = "\(url.deletingPathExtension().lastPathComponent)-unreadable-\(UUID().uuidString.prefix(8)).json"
        try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(kept))
        throw PersistenceError.unreadable(file: url.lastPathComponent, keptAs: kept)
    }

    public func save(_ value: Value) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(Envelope(version: version, value: value)).write(to: url, options: .atomic)
    }
}
