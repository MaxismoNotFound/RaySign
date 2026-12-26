import CryptoKit
import Foundation

struct FileDigests {
    let sha1: Data
    let sha256: Data
}

enum FileHashing {
    static let chunkSize = 1 << 20

    static func digests(of url: URL) throws -> FileDigests {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var sha1 = Insecure.SHA1()
        var sha256 = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: chunkSize) }), !chunk.isEmpty {
            sha1.update(data: chunk)
            sha256.update(data: chunk)
        }
        return FileDigests(sha1: Data(sha1.finalize()), sha256: Data(sha256.finalize()))
    }
}

public extension Data {
    var sha256Hex: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
