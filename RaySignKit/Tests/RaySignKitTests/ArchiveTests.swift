import XCTest
@testable import RaySignKit

final class ArchiveTests: TemporaryFolderTestCase {
    private func open(_ build: (inout ZipBuilder) -> Void, limits: ArchiveLimits = ArchiveLimits()) throws -> ZipReader {
        var builder = ZipBuilder()
        build(&builder)
        return try ZipReader(url: write(builder.data, "\(UUID()).ipa"), limits: limits)
    }

    func testWrittenArchiveReadsBackIdentically() throws {
        let content = Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        let source = try write(content, "content.bin")
        for level in CompressionLevel.allCases {
            let archive = folder.appendingPathComponent("\(level).zip")
            let writer = try ZipWriter(url: archive, level: level)
            try writer.addDirectory("Payload")
            var written = 0
            try writer.addFile("Payload/ünï.bin", from: source, executable: true) { written += $0 }
            try writer.finish()
            XCTAssertEqual(written, content.count)

            let reader = try ZipReader(url: archive)
            XCTAssertEqual(reader.entries.map(\.path), ["Payload", "Payload/ünï.bin"])
            XCTAssertTrue(reader.entries[0].isDirectory)
            XCTAssertTrue(reader.entries[1].isExecutable)
            XCTAssertEqual(try reader.data(for: reader.entries[1]), content)
            XCTAssertEqual(try reader.prefix(of: reader.entries[1], count: 10), content.prefix(10))
        }
    }

    func testUnsafePathsAreRejected() {
        for path in ["../evil", "Payload/../../evil", "/etc/passwd", "Payload//x", "Payload/./x", "a\\..\\b", "Payload/new\nline"] {
            assertThrows(ArchiveError.unsafePath(path)) { try open { $0.add(path) } }
        }
    }

    func testDangerousEntriesAreRejected() {
        assertThrows(ArchiveError.symbolicLink("Payload/link")) { try open { $0.add("Payload/link", Data("/etc".utf8), mode: 0o120777) } }
        assertThrows(ArchiveError.duplicateEntry("a")) { try open { $0.add("a"); $0.add("a") } }
        assertThrows(ArchiveError.encrypted("a")) { try open { $0.add("a", flags: 1) } }
        assertThrows(ArchiveError.unsupportedCompression("a")) { try open { $0.add("a", method: 14) } }
    }

    func testLimits() {
        var limits = ArchiveLimits()
        limits.maximumEntries = 1
        assertThrows(ArchiveError.tooManyEntries) { try open({ $0.add("a"); $0.add("b") }, limits: limits) }
        limits = ArchiveLimits()
        limits.maximumTotalBytes = 100
        assertThrows(ArchiveError.tooLarge) { try open({ $0.add("a", claimedSize: 101) }, limits: limits) }
        // 3 GB claimed from a few bytes.
        assertThrows(ArchiveError.tooLarge) { try open { $0.add("bomb", Data(count: 10), claimedSize: 3 << 30) } }
    }

    func testContentThatDoesNotMatchTheDirectoryIsRejected() throws {
        let wrongSum = try open { $0.add("a", Data("hello".utf8), checksum: 1) }
        assertThrows(ArchiveError.corrupted("a")) { try wrongSum.data(for: wrongSum.entries[0]) }
    }

    func testFilesThatAreNotArchives() throws {
        assertThrows(ArchiveError.unreadable) { try ZipReader(url: self.write(Data("not a zip".utf8), "a.ipa")) }
        assertThrows(ArchiveError.unreadable) { try ZipReader(url: self.write(Data(), "b.ipa")) }
        assertThrows(ArchiveError.unreadable) { try ZipReader(url: self.folder.appendingPathComponent("missing.ipa")) }
    }

    func testTruncatedAndDamagedArchivesNeverCrash() throws {
        let original = try Fixture.data("sample.ipa")
        // An archive without the last two bytes, the length of its empty comment, is still complete.
        for count in stride(from: 0, to: original.count - 2, by: max(1, original.count / 40)) {
            let url = try write(original.prefix(count), "cut.ipa")
            XCTAssertThrowsError(try IPAInspector.inspect(url))
        }
        var random = SeededRandom(seed: 7)
        for _ in 0..<150 {
            var damaged = original
            for _ in 0..<4 { damaged[Int.random(in: 0..<damaged.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            let url = try write(damaged, "damaged.ipa")
            // Some changes are harmless; the point is that none crash.
            _ = try? IPAInspector.inspect(url)
        }
    }

    // MARK: Inspection

    func testInspectingTheSampleApp() throws {
        let app = try IPAInspector.inspect(Fixture.url("sample.ipa"))
        XCTAssertEqual(app.metadata, AppMetadata(
            bundleIdentifier: "app.raysign.sample", name: "Ray Sample", version: "1.4.0", build: "27", minimumOSVersion: "17.0", executable: "Sample"
        ))
        XCTAssertEqual(app.nested.map(\.path), ["Frameworks/Kit.framework", "PlugIns/Widget.appex"])
        XCTAssertEqual(app.nested.map(\.kind), [.framework, .appExtension])
        XCTAssertFalse(app.isEncrypted)
        XCTAssertEqual(app.icon?.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        XCTAssertGreaterThan(app.installedSize, 0)
    }

    func testArchivesWithoutExactlyOneApp() throws {
        var empty = ZipBuilder()
        empty.add("Payload/readme.txt")
        assertThrows(SigningError.noApplication) { try IPAInspector.inspect(self.write(empty.data, "none.ipa")) }
        var two = ZipBuilder()
        two.add("Payload/A.app/Info.plist")
        two.add("Payload/B.app/Info.plist")
        assertThrows(SigningError.multipleApplications) { try IPAInspector.inspect(self.write(two.data, "two.ipa")) }
        var broken = ZipBuilder()
        broken.add("Payload/A.app/Info.plist", Data("nonsense".utf8))
        assertThrows(SigningError.invalidInfoPlist("Info.plist")) { try IPAInspector.inspect(self.write(broken.data, "broken.ipa")) }
    }

    func testAppStoreEncryptionIsDetected() throws {
        var binary = try Fixture.entry("Payload/Sample.app/PlugIns/Widget.appex/Widget")
        // Append LC_ENCRYPTION_INFO_64 (cryptid 1) after the existing load commands.
        let commands = Int(try ByteReader(binary).uint32LE(16)), size = Int(try ByteReader(binary).uint32LE(20))
        var command = Data()
        for value in [0x2C, 24, 0x4000, 0x4000, 1, 0] as [UInt32] { command.append(le: value) }
        binary.replaceSubrange((32 + size)..<(32 + size + 24), with: command)
        binary.replaceSubrange(16..<24, with: withUnsafeBytes(of: (UInt32(commands + 1), UInt32(size + 24))) { Data($0) })

        XCTAssertTrue(try XCTUnwrap(MachOFile(binary).slices.first).isEncrypted)
        XCTAssertTrue(MachOFile.isEncrypted(prefix: binary.prefix(256 << 10)))
    }
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}
