import CryptoKit
import Foundation

struct CodeDirectory {
    let blob: Data
    let hashType: UInt8
    let hashSize: Int
    let pageShift: Int
    let codeLimit: Int
    let identifier: String
    let teamIdentifier: String?
    private let hashOffset: Int
    private let codeSlotCount: Int
    private let specialSlotCount: Int

    init(_ blob: Data) throws {
        let reader = ByteReader(blob)
        self.blob = reader.data
        guard try reader.uint32BE(0) == 0xFADE_0C02, try reader.intBE(4) == blob.count else {
            throw MachOError.malformed("invalid code directory")
        }
        let version = try reader.uint32BE(8)
        hashOffset = try reader.intBE(16)
        identifier = try reader.cString(try reader.intBE(20), limit: blob.count)
        specialSlotCount = try reader.intBE(24)
        codeSlotCount = try reader.intBE(28)
        let shortLimit = try reader.intBE(32)
        hashSize = Int(try reader.uint8(36))
        hashType = try reader.uint8(37)
        pageShift = Int(try reader.uint8(39))
        let teamOffset = version >= 0x20200 ? try reader.intBE(48) : 0
        teamIdentifier = teamOffset > 0 ? try reader.cString(teamOffset, limit: blob.count) : nil
        let longLimit = version >= 0x20300 ? try reader.uint64BE(56) : 0
        codeLimit = longLimit > 0 ? Int(clamping: longLimit) : shortLimit
        guard (12...16).contains(pageShift), (hashType == 1 && hashSize == 20) || (hashType == 2 && hashSize == 32) else {
            throw MachOError.unsupported("unknown signature hash")
        }
        guard specialSlotCount <= 32,
              hashOffset >= specialSlotCount * hashSize,
              codeSlotCount <= (blob.count - hashOffset) / hashSize
        else { throw MachOError.malformed("invalid code directory slots") }
    }

    func hash(_ data: Data) -> Data {
        hashType == 1 ? Data(Insecure.SHA1.hash(data: data)) : Data(SHA256.hash(data: data))
    }

    /// Slot numbers follow Apple's layout: 1 Info.plist, 2 requirements, 3 CodeResources, 5 entitlements, 7 DER entitlements.
    func specialSlot(_ number: Int) -> Data? {
        guard number <= specialSlotCount else { return nil }
        let start = hashOffset - number * hashSize
        let value = blob.subdata(in: start..<(start + hashSize))
        return value.allSatisfy { $0 == 0 } ? nil : value
    }

    /// True when every page of `slice` up to the code limit matches its recorded hash.
    func matches(slice: Data) -> Bool {
        let pageSize = 1 << pageShift
        guard codeLimit > 0, codeLimit <= slice.count,
              codeSlotCount == (codeLimit + pageSize - 1) / pageSize else { return false }
        for index in 0..<codeSlotCount {
            let start = index * pageSize
            let page = slice[(slice.startIndex + start)..<(slice.startIndex + min(start + pageSize, codeLimit))]
            let expected = hashOffset + index * hashSize
            guard hash(page) == blob.subdata(in: expected..<(expected + hashSize)) else { return false }
        }
        return true
    }
}

/// The embedded signature of one Mach-O slice.
struct CodeSignature {
    static let superBlobMagic: UInt32 = 0xFADE_0CC0

    let directories: [CodeDirectory]
    private let blobs: [UInt32: Data]

    init(_ data: Data) throws {
        let reader = ByteReader(data)
        do {
            guard try reader.uint32BE(0) == Self.superBlobMagic else { throw MachOError.malformed("invalid signature") }
            let count = try reader.intBE(8)
            guard count <= 64 else { throw MachOError.malformed("invalid signature") }
            var blobs: [UInt32: Data] = [:]
            for index in 0..<count {
                let type = try reader.uint32BE(12 + index * 8)
                let offset = try reader.intBE(16 + index * 8)
                guard blobs[type] == nil else { throw MachOError.malformed("duplicate signature slot") }
                blobs[type] = try reader.bytes(offset, try reader.intBE(offset + 4))
            }
            self.blobs = blobs
            directories = try blobs.keys.filter { $0 == 0 || (0x1000..<0x1006).contains($0) }.sorted()
                .map { try CodeDirectory(blobs[$0] ?? Data()) }
        } catch is ByteReader.OutOfBounds {
            throw MachOError.malformed("the signature is truncated")
        }
    }

    func blob(_ slot: UInt32) -> Data? { blobs[slot] }

    /// Entitlements as an XML property list, without the 8-byte blob header.
    var entitlements: Data? { blobs[5].flatMap { $0.count > 8 ? Data($0.dropFirst(8)) : nil } }
    var cms: Data? { blobs[0x10000].flatMap { $0.count > 8 ? Data($0.dropFirst(8)) : nil } }

    /// Reads the entitlements an app was originally signed with, if it was signed at all.
    static func entitlements(ofBinaryAt url: URL) throws -> PropertyList? {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let slice = try MachOFile(data).slices.last(where: { $0.signature != nil }), let range = slice.signature else { return nil }
        let start = slice.offset + range.lowerBound
        // A damaged old signature only means there is nothing to carry over: it is replaced anyway.
        guard let signature = try? CodeSignature(data.subdata(in: start..<(start + range.count))),
              let xml = signature.entitlements else { return nil }
        return try? PropertyListFile.decode(xml).0
    }
}
