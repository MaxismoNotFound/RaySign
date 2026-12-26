import CMinizip
import Foundation

public enum CompressionLevel: String, Codable, CaseIterable, Sendable {
    case none, fast, balanced, smallest

    var zlibLevel: Int32 {
        switch self {
        case .none: 0
        case .fast: 1
        case .balanced: 6
        case .smallest: 9
        }
    }
}

/// Writes a ZIP file as a stream, so packaging time grows linearly with the bundle.
final class ZipWriter {
    private var handle: zipFile?
    private let level: CompressionLevel

    init(url: URL, level: CompressionLevel) throws {
        self.level = level
        handle = url.withUnsafeFileSystemRepresentation { $0.flatMap { zipOpen64($0, APPEND_STATUS_CREATE) } }
        if handle == nil { throw ArchiveError.writeFailed(url.lastPathComponent) }
    }

    deinit { if let handle { zipClose(handle, nil) } }

    func addDirectory(_ path: String) throws {
        try open(path + "/", mode: 0o040755, level: 0, large: false)
        try closeEntry(path)
    }

    func addFile(_ path: String, from url: URL, executable: Bool, progress: (Int) throws -> Void) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try open(path, mode: executable ? 0o100755 : 0o100644, level: level.zlibLevel, large: size >= 0xFFFF_0000)
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        while let chunk = try autoreleasepool(invoking: { try input.read(upToCount: 256 << 10) }), !chunk.isEmpty {
            let status = chunk.withUnsafeBytes { zipWriteInFileInZip(handle, $0.baseAddress, UInt32($0.count)) }
            guard status == ZIP_OK else { throw ArchiveError.writeFailed(path) }
            try progress(chunk.count)
        }
        try closeEntry(path)
    }

    func finish() throws {
        guard let handle else { return }
        self.handle = nil
        guard zipClose(handle, nil) == ZIP_OK else { throw ArchiveError.writeFailed("archive") }
    }

    private func open(_ path: String, mode: UInt, level: Int32, large: Bool) throws {
        var info = zip_fileinfo()
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        info.tmz_date.tm_year = numericCast(now.year ?? 2025)
        info.tmz_date.tm_mon = numericCast((now.month ?? 1) - 1)
        info.tmz_date.tm_mday = numericCast(now.day ?? 1)
        info.tmz_date.tm_hour = numericCast(now.hour ?? 0)
        info.tmz_date.tm_min = numericCast(now.minute ?? 0)
        info.tmz_date.tm_sec = numericCast(now.second ?? 0)
        info.external_fa = mode << 16
        let unixHost: UInt = 3 << 8 | 20
        let utf8Names: UInt = 1 << 11
        let status = zipOpenNewFileInZip4_64(
            handle, path, &info, nil, 0, nil, 0, nil,
            level == 0 ? 0 : 8, level, 0,
            -15, 8, 0, nil, 0,
            unixHost, utf8Names, large ? 1 : 0
        )
        guard status == ZIP_OK else { throw ArchiveError.writeFailed(path) }
    }

    private func closeEntry(_ path: String) throws {
        guard zipCloseFileInZip(handle) == ZIP_OK else { throw ArchiveError.writeFailed(path) }
    }
}
