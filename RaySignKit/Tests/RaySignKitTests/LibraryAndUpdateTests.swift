import XCTest
@testable import RaySignKit

final class VersionTests: XCTestCase {
    func testOrder() throws {
        let ordered = ["0.9", "1.0-alpha", "1.0-alpha.1", "1.0-alpha.beta", "1.0b2", "1.0-beta.10", "1.0-rc1", "1.0", "1.0.1", "1.9", "1.10", "2", "2026.12.1"]
        let versions = try ordered.map { try XCTUnwrap(AppVersion($0), $0) }
        for index in versions.indices.dropLast() {
            XCTAssertLessThan(versions[index], versions[index + 1], "\(ordered[index]) < \(ordered[index + 1])")
        }
    }

    func testEqualForms() throws {
        for (left, right) in [("1.0", "1"), ("v1.2", "1.2.0"), ("1.2.3+45", "1.2.3"), ("1.2 (300)", "1.2"), ("1.0-BETA2", "1.0b2"), ("01.2", "1.2")] {
            XCTAssertEqual(try XCTUnwrap(AppVersion(left)), try XCTUnwrap(AppVersion(right)), "\(left) = \(right)")
        }
    }

    func testUnreadableVersions() {
        for text in ["", "latest", "1..2", "1.x", ".5", "1.2.", "one", "1.2 final cut", "99999999999999999999999", String(repeating: "1.", count: 80) + "1"] {
            XCTAssertNil(AppVersion(text), text)
        }
    }
}

final class UpdateTests: XCTestCase {
    private func app(_ version: String?, build: String? = "27", identifier: String = "app.raysign.sample", importedAt: TimeInterval = 0) -> LibraryApp {
        LibraryApp(
            id: UUID(), metadata: AppMetadata(bundleIdentifier: identifier, name: "Sample", version: version, build: build, minimumOSVersion: nil, executable: "S"),
            nested: [], isEncrypted: false, archiveSize: 0, digest: "", importedAt: Date(timeIntervalSince1970: importedAt), origin: nil
        )
    }

    private func find(_ library: [LibraryApp], _ offered: [String], os: String = "18.0") throws -> UpdateReport {
        var sources: [SourceRecord] = [], catalogs: [URL: SourceCatalog] = [:]
        for (index, version) in offered.enumerated() {
            let url = try XCTUnwrap(URL(string: "https://\(index).com"))
            sources.append(SourceRecord(url: url, name: "Source \(index)", addedAt: Date()))
            catalogs[url] = try SourceParser.parse(SourceTests.source(version: version))
        }
        return UpdateFinder.find(library: library, sources: sources, catalogs: catalogs, osVersion: try XCTUnwrap(AppVersion(os)))
    }

    func testNewerVersionsOnly() throws {
        XCTAssertEqual(try find([app("1.4.0")], ["2.0"]).updates.map(\.version.version), ["2.0"])
        XCTAssertEqual(try find([app("2.0", build: "40")], ["2.0"]), UpdateReport())
        XCTAssertEqual(try find([app("3.0")], ["2.0"]), UpdateReport())
        XCTAssertEqual(try find([app("1.0", identifier: "App.RaySign.Sample")], ["2.0"]), UpdateReport(), "Identifiers are case sensitive")
        XCTAssertEqual(try find([app("2.0", build: "39")], ["2.0"]).updates.count, 1, "A newer build of the same version")
    }

    func testOneEntryPerAppAcrossSources() throws {
        let report = try find([app("1.0"), app("1.5", importedAt: 1)], ["1.9", "1.10", "1.10", "0.5"])
        let update = try XCTUnwrap(report.updates.first)
        XCTAssertEqual(report.updates.count, 1)
        XCTAssertEqual(update.recordedVersion, "1.5", "The newest recorded version counts")
        XCTAssertEqual(update.version.version, "1.10")
        XCTAssertEqual(update.sourceName, "Source 1", "Equal versions follow the source order")
        XCTAssertEqual(update.otherSources, ["Source 0", "Source 2"])
    }

    func testVersionsThisDeviceCannotRunAreSkipped() throws {
        XCTAssertEqual(try find([app("1.0")], ["2.0"], os: "16.0"), UpdateReport())
    }

    func testVersionsThatCannotBeComparedAreListedSeparately() throws {
        for (recorded, offered) in [(nil, "2.0"), ("nightly", "2.0"), ("1.0", "nightly")] as [(String?, String)] {
            let report = try find([app(recorded)], [offered])
            XCTAssertTrue(report.updates.isEmpty)
            XCTAssertEqual(report.incomparable.map(\.sourceVersion), [offered])
        }
    }
}

final class LibraryTests: TemporaryFolderTestCase {
    @MainActor
    func testImportHistoryAndRemoval() async throws {
        let layout = try StorageLayout(root: folder.appendingPathComponent("store"))
        let library = LibraryManager(layout: layout)
        let app = try await library.add(Fixture.url("sample.ipa"), expectedIdentifier: "app.raysign.sample")
        XCTAssertNotNil(library.ipa(for: app))
        XCTAssertNotNil(library.icon(for: app))
        let again = try await library.add(Fixture.url("sample.ipa"))
        XCTAssertEqual(again.id, app.id, "The same file is stored once")

        var options = SigningOptions()
        options.displayName = "Other"
        let good = SigningConfiguration(certificateID: UUID(), profileID: "p", options: options)
        let bad = SigningConfiguration(certificateID: UUID(), profileID: "q", options: SigningOptions())
        let result = SigningResult(output: folder, metadata: app.metadata, verification: VerificationReport(), removedEntitlements: [:])
        let success = SigningRecord(configuration: good, certificateName: "C", profileName: "P", outcome: .succeeded(SignedApp(result)))
        try FileManager.default.createDirectory(at: layout.signedFolder, withIntermediateDirectories: true)
        try Data("ipa".utf8).write(to: library.signedURL(success.id))
        try library.record(success, for: app.id)
        try library.record(SigningRecord(configuration: bad, certificateName: "C", profileName: "P", outcome: .failed("No")), for: app.id)
        XCTAssertGreaterThan(library.storageUsed, 3)

        let reloaded = LibraryManager(layout: layout)
        let stored = try XCTUnwrap(reloaded.app(app.id))
        XCTAssertEqual(stored.history.count, 2)
        XCTAssertEqual(stored.lastConfiguration, good, "A successful configuration is preferred for reuse")
        XCTAssertNotNil(reloaded.signedIPA(for: success))

        try reloaded.remove(app.id, keepingRecord: true)
        XCTAssertNil(reloaded.ipa(for: app))
        XCTAssertNil(reloaded.signedIPA(for: success))
        XCTAssertEqual(reloaded.app(app.id)?.history.count, 2)
        let restored = try await reloaded.add(Fixture.url("sample.ipa"))
        XCTAssertEqual(restored.id, app.id, "Importing again brings the file back")
        XCTAssertNotNil(reloaded.ipa(for: app))

        try reloaded.remove(app.id, keepingRecord: false)
        XCTAssertTrue(LibraryManager(layout: layout).apps.isEmpty)
        XCTAssertEqual(reloaded.storageUsed, 0)
    }

    @MainActor
    func testRejectedImportsLeaveNothingBehind() async throws {
        let layout = try StorageLayout(root: folder.appendingPathComponent("store"))
        let library = LibraryManager(layout: layout)
        await assertThrows(LibraryError.unexpectedApp(expected: "bank.app", found: "app.raysign.sample")) {
            try await library.add(Fixture.url("sample.ipa"), expectedIdentifier: "bank.app")
        }
        let broken = try write(Data("nope".utf8), "broken.ipa")
        await assertThrows(ArchiveError.unreadable) { try await library.add(broken) }
        XCTAssertTrue(library.apps.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: layout.importedFolder.path), [])
    }

    // MARK: Persistence

    func testUnreadableFilesAreKept() throws {
        let url = try write(Data("{ broken".utf8), "data.json")
        let file = VersionedFile<[String]>(url: url)
        XCTAssertThrowsError(try file.load()) { error in
            guard case PersistenceError.unreadable(_, let kept) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(try? Data(contentsOf: self.folder.appendingPathComponent(kept)), Data("{ broken".utf8))
        }
        XCTAssertNil(try file.load(), "The next launch starts fresh")
        try file.save(["a"])
        XCTAssertEqual(try file.load(), ["a"])

        let newer = VersionedFile<[String]>(url: try write(Data(#"{"version": 99, "value": ["future"]}"#.utf8), "newer.json"))
        XCTAssertThrowsError(try newer.load(), "Data from a newer version isn't guessed at")
    }

    func testStorageIsExcludedFromBackup() throws {
        let layout = try StorageLayout(root: folder.appendingPathComponent("store"))
        XCTAssertEqual(try layout.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
}
