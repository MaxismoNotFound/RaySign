import Foundation

public enum MachOError: LocalizedError, Equatable {
    case notMachO
    case malformed(String)
    case unsupported(String)
    case encrypted

    public var errorDescription: String? {
        switch self {
        case .notMachO: "The file isn't an iOS binary."
        case .malformed(let reason): "The app's binary is damaged: \(reason)."
        case .unsupported(let reason): "The app's binary isn't supported: \(reason)."
        case .encrypted: "This app is encrypted by the App Store. Encrypted apps can't be re-signed."
        }
    }
}

struct MachOSlice {
    let offset: Int
    let size: Int
    let fileType: UInt32
    let isEncrypted: Bool
    /// Location of the signature inside the slice.
    let signature: Range<Int>?

    var isExecutable: Bool { fileType == 2 }
}

/// A strict Mach-O reader. The signing core trusts load commands blindly, so every structure it
/// follows is checked here first.
struct MachOFile {
    let slices: [MachOSlice]

    private static let fatMagic: UInt32 = 0xCAFE_BABE
    private static let fatMagic64: UInt32 = 0xCAFE_BABF
    private static let magic32: UInt32 = 0xFEED_FACE
    private static let magic64: UInt32 = 0xFEED_FACF

    static func isMachO(_ prefix: Data) -> Bool {
        let reader = ByteReader(prefix)
        guard let big = try? reader.uint32BE(0) else { return false }
        // Java class files share the universal magic; their version field is larger than any real count.
        if big == fatMagic, let count = try? reader.intBE(4) { return (1...16).contains(count) }
        return [fatMagic, fatMagic64, magic32, magic64, magic32.byteSwapped, magic64.byteSwapped].contains(big)
    }

    static func isUniversal(_ prefix: Data) -> Bool { (try? ByteReader(prefix).uint32BE(0)) == fatMagic }

    static func isMachO(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return isMachO((try? handle.read(upToCount: 8)) ?? Data())
    }

    init(_ data: Data) throws {
        let reader = ByteReader(data)
        do {
            let big = try reader.uint32BE(0)
            if big == Self.fatMagic {
                let count = try reader.intBE(4)
                guard (1...16).contains(count) else { throw MachOError.malformed("invalid architecture count") }
                var used: [Range<Int>] = []
                slices = try (0..<count).map { index in
                    let entry = 8 + index * 20
                    let offset = try reader.intBE(entry + 8)
                    let size = try reader.intBE(entry + 12)
                    guard offset >= 8 + count * 20, offset % 4 == 0, size > 0, offset <= reader.count - size else {
                        throw MachOError.malformed("an architecture lies outside the file")
                    }
                    let range = offset..<(offset + size)
                    guard !used.contains(where: { $0.overlaps(range) }) else {
                        throw MachOError.malformed("architectures overlap")
                    }
                    used.append(range)
                    return try Self.readSlice(reader, offset: offset, size: size)
                }
            } else if big == Self.fatMagic64 {
                throw MachOError.unsupported("64-bit universal header")
            } else {
                slices = [try Self.readSlice(reader, offset: 0, size: reader.count)]
            }
        } catch is ByteReader.OutOfBounds {
            throw MachOError.malformed("it ends unexpectedly")
        }
    }

    /// Checks for App Store encryption using only the start of a file. Slices beyond the prefix are ignored.
    static func isEncrypted(prefix: Data) -> Bool {
        let reader = ByteReader(prefix)
        var offsets = [0]
        if (try? reader.uint32BE(0)) == fatMagic, let count = try? reader.intBE(4), (1...16).contains(count) {
            offsets = (0..<count).compactMap { try? reader.intBE(8 + $0 * 20 + 8) }
        }
        return offsets.contains { offset in
            var encrypted = false
            try? forEachCommand(reader, offset: offset, size: reader.count - offset) { command, position, _ in
                if command == 0x21 || command == 0x2C { encrypted = try encrypted || reader.uint32LE(position + 16) != 0 }
            }
            return encrypted
        }
    }

    @discardableResult
    private static func forEachCommand(
        _ reader: ByteReader, offset: Int, size: Int,
        _ visit: (UInt32, Int, Int) throws -> Void
    ) throws -> (headerSize: Int, commandsEnd: Int) {
        let magic = try reader.uint32LE(offset)
        guard magic == magic64 || magic == magic32 else {
            if magic == magic64.byteSwapped || magic == magic32.byteSwapped { throw MachOError.unsupported("big-endian code") }
            throw MachOError.notMachO
        }
        let headerSize = magic == magic64 ? 32 : 28
        let count = try reader.intLE(offset + 16)
        let commandsEnd = headerSize + (try reader.intLE(offset + 20))
        guard count <= 100_000, commandsEnd <= size else { throw MachOError.malformed("load commands are too large") }
        var position = headerSize
        for _ in 0..<count {
            guard position + 8 <= commandsEnd else { throw MachOError.malformed("load commands are truncated") }
            let command = try reader.uint32LE(offset + position)
            let length = try reader.intLE(offset + position + 4)
            guard length >= 8, length % 4 == 0, length <= commandsEnd - position else {
                throw MachOError.malformed("a load command has an invalid size")
            }
            try visit(command, offset + position, length)
            position += length
        }
        return (headerSize, commandsEnd)
    }

    private static func readSlice(_ reader: ByteReader, offset: Int, size: Int) throws -> MachOSlice {
        guard size >= 32, size <= Int(Int32.max) else { throw MachOError.malformed("invalid architecture size") }
        var encrypted = false
        var signature: Range<Int>?
        var linkEditEnd: Int?
        var firstSection = Int.max

        let (_, commandsEnd) = try forEachCommand(reader, offset: offset, size: size) { command, position, length in
            switch command {
            case 0x19, 0x1: // LC_SEGMENT_64, LC_SEGMENT
                let wide = command == 0x19
                let segmentSize = wide ? 72 : 56
                let sectionSize = wide ? 80 : 68
                guard length >= segmentSize else { throw MachOError.malformed("a segment is truncated") }
                let sections = try reader.intLE(position + (wide ? 64 : 48))
                guard sections <= (length - segmentSize) / sectionSize else {
                    throw MachOError.malformed("a segment lists too many sections")
                }
                let fileOffset = wide ? try reader.uint64LE(position + 40) : UInt64(try reader.uint32LE(position + 32))
                let fileSize = wide ? try reader.uint64LE(position + 48) : UInt64(try reader.uint32LE(position + 36))
                guard fileOffset <= UInt64(size), fileSize <= UInt64(size) - fileOffset else {
                    throw MachOError.malformed("a segment lies outside the file")
                }
                // Names are fixed 16-byte fields that the core reads with strcmp.
                let name = try reader.bytes(position + 8, 16)
                if name.starts(with: Data("__LINKEDIT\0".utf8)) { linkEditEnd = Int(fileOffset + fileSize) }
                for index in 0..<sections {
                    let section = position + segmentSize + index * sectionSize
                    let length = wide ? try reader.uint64LE(section + 40) : UInt64(try reader.uint32LE(section + 36))
                    let start = try reader.intLE(section + (wide ? 48 : 40))
                    let type = try reader.uint32LE(section + (wide ? 64 : 56)) & 0xFF
                    let isZeroFill = [1, 12, 18].contains(type)
                    if start > 0, !isZeroFill {
                        guard start <= size, length <= UInt64(size - start) else {
                            throw MachOError.malformed("a section lies outside the file")
                        }
                        firstSection = min(firstSection, start)
                    }
                }
            case 0x21, 0x2C: // LC_ENCRYPTION_INFO, LC_ENCRYPTION_INFO_64
                guard length >= 20 else { throw MachOError.malformed("encryption info is truncated") }
                encrypted = try encrypted || reader.uint32LE(position + 16) != 0
            case 0x1D: // LC_CODE_SIGNATURE
                guard length >= 16, signature == nil else { throw MachOError.malformed("invalid signature command") }
                let start = try reader.intLE(position + 8)
                let count = try reader.intLE(position + 12)
                guard start >= 32, count >= 12, start <= size - count else {
                    throw MachOError.malformed("the signature lies outside the file")
                }
                signature = start..<(start + count)
            default:
                break
            }
        }

        guard linkEditEnd != nil else { throw MachOError.malformed("it has no link-edit segment") }
        if let signature {
            guard signature.lowerBound >= commandsEnd else { throw MachOError.malformed("the signature overlaps the header") }
            // The core trusts the length inside an existing signature.
            if try reader.uint32BE(offset + signature.lowerBound) == CodeSignature.superBlobMagic {
                let length = try reader.intBE(offset + signature.lowerBound + 4)
                guard length <= signature.count else { throw MachOError.malformed("the signature has an invalid length") }
            }
        } else {
            // A new load command is written after the existing ones and must not overwrite code.
            guard firstSection == Int.max || firstSection - commandsEnd >= 16 else {
                throw MachOError.unsupported("no room for a signature command")
            }
        }
        return MachOSlice(
            offset: offset, size: size,
            fileType: try reader.uint32LE(offset + 12),
            isEncrypted: encrypted, signature: signature
        )
    }
}
