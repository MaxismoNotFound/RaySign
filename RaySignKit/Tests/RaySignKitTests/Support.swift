import Foundation
import XCTest
@testable import RaySignKit

/// Files made by Scripts/make-fixtures.sh. A missing folder fails the test instead of skipping it.
enum Fixture {
    static let password = "correct-horse"
    static let team = "RAYTEST001"

    static func url(_ name: String) throws -> URL {
        let folder = try XCTUnwrap(ProcessInfo.processInfo.environment["RAYSIGN_FIXTURES"], "Run Scripts/make-fixtures.sh and set RAYSIGN_FIXTURES")
        return URL(fileURLWithPath: folder).appendingPathComponent(name)
    }

    static func data(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }
    static func identity(_ name: String = "valid") throws -> SigningIdentity { try SigningIdentity(p12: data("\(name).p12"), password: password) }
    static func profile(_ name: String = "wildcard") throws -> ProvisioningProfile { try ProvisioningProfile(data: data("\(name).mobileprovision")) }

    static func entry(_ path: String) throws -> Data {
        let reader = try ZipReader(url: url("sample.ipa"))
        return try reader.data(for: XCTUnwrap(reader.entry(at: path)))
    }
}

class TemporaryFolderTestCase: XCTestCase {
    private(set) var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func write(_ data: Data, _ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }
}

func assertThrows<E: Error & Equatable, T>(_ expected: E, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> T) {
    XCTAssertThrowsError(try body(), file: file, line: line) { XCTAssertEqual($0 as? E, expected, "\($0)", file: file, line: line) }
}

func assertThrows<E: Error & Equatable, T>(_ expected: E, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> T) async {
    do {
        _ = try await body()
        XCTFail("Expected \(expected)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? E, expected, "\(error)", file: file, line: line)
    }
}

final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    var count: Int { lock.withLock { values.count } }

    func save(_ secret: Data, for account: String) throws { lock.withLock { values[account] = secret } }
    func read(_ account: String) throws -> Data {
        guard let value = lock.withLock({ values[account] }) else { throw SecretStoreError.notFound }
        return value
    }
    func delete(_ account: String) throws { lock.withLock { values[account] = nil } }
}

/// Builds ZIP files byte by byte, including ones no well-behaved tool would write.
struct ZipBuilder {
    private var body = Data()
    private var directory = Data()
    private var count: UInt16 = 0

    mutating func add(_ name: String, _ content: Data = Data(), mode: UInt32 = 0o100644, flags: UInt16 = 0, method: UInt16 = 0, claimedSize: UInt32? = nil, checksum: UInt32? = nil) {
        let crc = checksum ?? Self.crc32(content)
        let size = claimedSize ?? UInt32(content.count)
        let offset = UInt32(body.count)
        var common = Data()
        common.append(le: 20 as UInt16)
        common.append(le: flags)
        common.append(le: method)
        common.append(le: 0 as UInt32)
        common.append(le: crc)
        common.append(le: UInt32(content.count))
        common.append(le: size)
        common.append(le: UInt16(name.utf8.count))
        common.append(le: 0 as UInt16)
        body.append(le: 0x0403_4B50 as UInt32)
        body.append(common)
        body.append(Data(name.utf8))
        body.append(content)
        directory.append(le: 0x0201_4B50 as UInt32)
        directory.append(le: UInt16(3 << 8 | 20))
        directory.append(common)
        directory.append(Data(count: 6))
        directory.append(le: mode << 16)
        directory.append(le: offset)
        directory.append(Data(name.utf8))
        count += 1
    }

    var data: Data {
        var end = Data()
        end.append(le: 0x0605_4B50 as UInt32)
        end.append(Data(count: 4))
        end.append(le: count)
        end.append(le: count)
        end.append(le: UInt32(directory.count))
        end.append(le: UInt32(body.count))
        end.append(Data(count: 2))
        return body + directory + end
    }

    private static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
        }
    }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(le value: T) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
