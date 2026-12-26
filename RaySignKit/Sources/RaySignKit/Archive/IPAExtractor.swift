import Foundation

enum IPAExtractor {
    /// Extracts `Payload/` into `folder` and returns the paths that were marked executable.
    /// `progress` receives the finished share of all bytes; throwing from it stops the extraction.
    static func extract(_ reader: ZipReader, to folder: URL, progress: (Double) throws -> Void) throws -> Set<String> {
        let entries = reader.entries.filter { entry in
            entry.path.hasPrefix("Payload/") && !entry.path.hasSuffix("/.DS_Store") && !entry.path.contains("__MACOSX")
        }
        let total = entries.reduce(UInt64(0)) { $0 + $1.uncompressedSize }
        try requireSpace(for: total, at: folder)

        var executables = Set<String>()
        var done: UInt64 = 0
        for entry in entries {
            let target = folder.appendingPathComponent(entry.path)
            if entry.isDirectory {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            // O_EXCL refuses names that differ only by case on a case-insensitive volume.
            let descriptor = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else { throw ArchiveError.duplicateEntry(entry.path) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            try reader.read(entry) { chunk in
                try handle.write(contentsOf: chunk)
                done += UInt64(chunk.count)
                try progress(Double(done) / Double(max(total, 1)))
                return true
            }
            if entry.isExecutable { executables.insert(entry.path) }
        }
        return executables
    }

    /// Signing needs room for the extracted app and for the new archive.
    private static func requireSpace(for size: UInt64, at folder: URL) throws {
        let required = Int64(clamping: size) * 2 + (64 << 20)
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: folder.path)
        if let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value, free < required {
            throw ArchiveError.notEnoughSpace(required: required)
        }
    }
}
