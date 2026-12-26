import Foundation

/// Bounds-checked integer access into untrusted binary data.
struct ByteReader {
    struct OutOfBounds: Error {}

    let data: Data

    init(_ data: Data) {
        // Slices keep their parent's indices; rebasing makes every offset start at zero.
        self.data = data.startIndex == 0 ? data : Data(data)
    }

    var count: Int { data.count }

    func bytes(_ offset: Int, _ length: Int) throws -> Data {
        guard offset >= 0, length >= 0, offset <= data.count, length <= data.count - offset else { throw OutOfBounds() }
        return data.subdata(in: offset..<(offset + length))
    }

    func uint8(_ offset: Int) throws -> UInt8 {
        guard offset >= 0, offset < data.count else { throw OutOfBounds() }
        return data[offset]
    }

    func uint32LE(_ offset: Int) throws -> UInt32 { UInt32(littleEndian: try load(offset)) }
    func uint32BE(_ offset: Int) throws -> UInt32 { UInt32(bigEndian: try load(offset)) }
    func uint64LE(_ offset: Int) throws -> UInt64 { UInt64(littleEndian: try load(offset)) }
    func uint64BE(_ offset: Int) throws -> UInt64 { UInt64(bigEndian: try load(offset)) }

    /// A 32-bit big-endian offset or length as Int.
    func intBE(_ offset: Int) throws -> Int { Int(try uint32BE(offset)) }
    func intLE(_ offset: Int) throws -> Int { Int(try uint32LE(offset)) }

    func cString(_ offset: Int, limit: Int) throws -> String {
        guard offset >= 0, offset < data.count, limit > offset else { throw OutOfBounds() }
        let end = min(limit, data.count)
        guard let terminator = data[offset..<end].firstIndex(of: 0) else { throw OutOfBounds() }
        return String(decoding: data[offset..<terminator], as: UTF8.self)
    }

    private func load<T: FixedWidthInteger>(_ offset: Int) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset >= 0, offset <= data.count - size else { throw OutOfBounds() }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
    }
}
