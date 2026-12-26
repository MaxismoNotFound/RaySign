import CMinizip
import Foundation

public struct ZipEntry: Sendable, Equatable {
    public let path: String
    public let isDirectory: Bool
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
    public let checksum: UInt32
    public let isExecutable: Bool
    fileprivate let position: UInt64
}

/// Reads a ZIP file. The whole directory is validated on open, before any content is touched.
public final class ZipReader {
    public let entries: [ZipEntry]
    private let index: [String: Int]
    private let handle: unzFile

    public init(url: URL, limits: ArchiveLimits = ArchiveLimits()) throws {
        guard let handle = url.withUnsafeFileSystemRepresentation({ $0.flatMap { unzOpen64($0) } }) else {
            throw ArchiveError.unreadable
        }
        do {
            entries = try Self.readDirectory(handle, limits: limits)
            index = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.path, $0) })
            self.handle = handle
        } catch {
            unzClose(handle)
            throw error
        }
    }

    deinit { unzClose(handle) }

    public func entry(at path: String) -> ZipEntry? { index[path].map { entries[$0] } }

    /// Reads a whole entry into memory. Use only for small files; larger ones throw.
    public func data(for entry: ZipEntry, limit: Int = 16 << 20) throws -> Data {
        guard entry.uncompressedSize <= UInt64(limit) else { throw ArchiveError.tooLarge }
        var result = Data(capacity: Int(entry.uncompressedSize))
        try read(entry) { chunk in
            result.append(contentsOf: chunk)
            return true
        }
        return result
    }

    /// Reads at most `count` bytes from the start of an entry.
    public func prefix(of entry: ZipEntry, count: Int) throws -> Data {
        var result = Data()
        try read(entry) { chunk in
            result.append(contentsOf: chunk.prefix(count - result.count))
            return result.count < count
        }
        return result
    }

    /// Streams an entry and checks its size and checksum. Return false from `consume` to stop early.
    public func read(_ entry: ZipEntry, consume: (UnsafeRawBufferPointer) throws -> Bool) throws {
        guard unzSetOffset64(handle, entry.position) == UNZ_OK, unzOpenCurrentFile(handle) == UNZ_OK else {
            throw ArchiveError.corrupted(entry.path)
        }
        var finished = false
        defer { if !finished { unzCloseCurrentFile(handle) } }

        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 256 << 10, alignment: 16)
        defer { buffer.deallocate() }
        var total: UInt64 = 0
        while true {
            let count = unzReadCurrentFile(handle, buffer.baseAddress, UInt32(buffer.count))
            guard count >= 0 else { throw ArchiveError.corrupted(entry.path) }
            if count == 0 { break }
            total += UInt64(count)
            // The directory declares the size; content that keeps going is an attack or damage.
            guard total <= entry.uncompressedSize else { throw ArchiveError.corrupted(entry.path) }
            guard try consume(UnsafeRawBufferPointer(rebasing: buffer[..<Int(count)])) else { return }
        }
        finished = true
        guard unzCloseCurrentFile(handle) == UNZ_OK, total == entry.uncompressedSize else {
            throw ArchiveError.corrupted(entry.path)
        }
    }

    private static func readDirectory(_ handle: unzFile, limits: ArchiveLimits) throws -> [ZipEntry] {
        var global = unz_global_info64()
        guard unzGetGlobalInfo64(handle, &global) == UNZ_OK else { throw ArchiveError.unreadable }
        guard global.number_entry <= UInt64(limits.maximumEntries) else { throw ArchiveError.tooManyEntries }
        guard global.number_entry > 0 else { throw ArchiveError.unreadable }

        var entries: [ZipEntry] = []
        entries.reserveCapacity(Int(global.number_entry))
        var seen = Set<String>()
        var total: UInt64 = 0
        var compressed: UInt64 = 0
        var status = unzGoToFirstFile(handle)
        while status == UNZ_OK {
            let entry = try currentEntry(handle)
            guard seen.insert(entry.path).inserted else { throw ArchiveError.duplicateEntry(entry.path) }
            let (sum, overflow) = total.addingReportingOverflow(entry.uncompressedSize)
            guard !overflow, sum <= limits.maximumTotalBytes else { throw ArchiveError.tooLarge }
            total = sum
            compressed = compressed.addingReportingOverflow(entry.compressedSize).partialValue
            entries.append(entry)
            guard entries.count <= limits.maximumEntries else { throw ArchiveError.tooManyEntries }
            status = unzGoToNextFile(handle)
        }
        guard status == UNZ_END_OF_LIST_OF_FILE else { throw ArchiveError.unreadable }
        if total > limits.ratioThreshold, total / max(compressed, 1) > limits.maximumRatio { throw ArchiveError.tooLarge }
        return entries
    }

    private static func currentEntry(_ handle: unzFile) throws -> ZipEntry {
        var info = unz_file_info64()
        var name = [CChar](repeating: 0, count: 2048)
        guard unzGetCurrentFileInfo64(handle, &info, &name, UInt(name.count - 1), nil, 0, nil, 0) == UNZ_OK else {
            throw ArchiveError.unreadable
        }
        let length = Int(info.size_filename)
        guard length < name.count,
              let raw = String(bytes: name[..<length].map { UInt8(bitPattern: $0) }, encoding: .utf8)
        else { throw ArchiveError.unsafePath("(unreadable file name)") }
        let path = try ArchivePath.validate(raw)
        let mode = (info.external_fa >> 16) & 0xFFFF
        if mode & 0o170000 == 0o120000 { throw ArchiveError.symbolicLink(path) }
        if info.flag & 1 != 0 { throw ArchiveError.encrypted(path) }
        guard info.compression_method == 0 || info.compression_method == 8 else {
            throw ArchiveError.unsupportedCompression(path)
        }
        return ZipEntry(
            path: path,
            isDirectory: raw.hasSuffix("/"),
            compressedSize: UInt64(info.compressed_size),
            uncompressedSize: UInt64(info.uncompressed_size),
            checksum: UInt32(truncatingIfNeeded: info.crc),
            isExecutable: mode & 0o111 != 0,
            position: UInt64(unzGetOffset64(handle))
        )
    }
}
