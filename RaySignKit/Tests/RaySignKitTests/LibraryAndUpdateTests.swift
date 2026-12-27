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

final class RedownloadTests: XCTestCase {
    private func find(_ version: String?, build: String? = nil, offered: String = "2.0", origin: Bool = true, isLoaded: Bool = true, isAdded: Bool = true) throws -> Redownload {
        let url = try XCTUnwrap(URL(string: "https://a.com"))
        let app = LibraryApp(
            id: UUID(), metadata: AppMetadata(bundleIdentifier: "app.raysign.sample", name: "Sample", version: version, build: build, minimumOSVersion: nil, executable: "S"),
            nested: [], isEncrypted: false, archiveSize: 0, digest: "", importedAt: Date(),
            origin: origin ? AppOrigin(sourceURL: url, sourceName: "A") : nil
        )
        return try Redownload.find(
            app, sources: isAdded ? [SourceRecord(url: url, name: "A", addedAt: Date())] : [],
            catalogs: isLoaded ? [url: try SourceParser.parse(SourceTests.source(version: offered))] : [:]
        )
    }

    func testFindsTheSameVersion() throws {
        XCTAssertEqual(try find("2.0").source.name, "A")
        XCTAssertEqual(try find("2").app.bundleIdentifier, "app.raysign.sample", "Another way to write the version")
        XCTAssertNoThrow(try find("2.0", build: "1"), "The build only decides between several")
        XCTAssertNoThrow(try find("nightly", offered: "nightly"), "A version that can't be compared can still be the same")
    }

    func testSaysWhyItCannot() throws {
        func assert(_ problem: Redownload.Problem, _ find: @autoclosure () throws -> Redownload, line: UInt = #line) {
            XCTAssertThrowsError(try find(), line: line) { XCTAssertEqual($0 as? Redownload.Problem, problem, line: line) }
        }
        assert(.notFromSource, try find("2.0", origin: false))
        assert(.sourceRemoved("A"), try find("2.0", isAdded: false))
        assert(.sourceNotLoaded("A"), try find("2.0", isLoaded: false))
        assert(.notListed("A"), try find("3.0"))
        assert(.notListed("A"), try find(nil))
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

    /// A signed app: the library, the entry and the record of the signed copy.
    @MainActor
    private func signedApp(_ name: String) async throws -> (LibraryManager, LibraryApp, SigningRecord) {
        let layout = try StorageLayout(root: folder.appendingPathComponent(name))
        let library = LibraryManager(layout: layout)
        let app = try await library.add(Fixture.url("sample.ipa"))
        let result = SigningResult(output: folder, metadata: app.metadata, verification: VerificationReport(), removedEntitlements: [:])
        let record = SigningRecord(
            configuration: SigningConfiguration(certificateID: UUID(), profileID: "p", options: SigningOptions()),
            certificateName: "C", profileName: "P", outcome: .succeeded(SignedApp(result))
        )
        try FileManager.default.createDirectory(at: layout.signedFolder, withIntermediateDirectories: true)
        try Data("ipa".utf8).write(to: library.signedURL(record.id))
        try library.record(record, for: app.id)
        return (library, app, record)
    }

    @MainActor
    func testCleaningUpKeepsWhatIsStillNeeded() async throws {
        for cleanup in Cleanup.allCases {
            let (library, app, record) = try await signedApp(cleanup.rawValue)
            try library.cleanUpAfterSigning(app.id, cleanup)
            XCTAssertEqual(library.ipa(for: app) != nil, cleanup == .nothing, "\(cleanup)")
            XCTAssertNotNil(library.signedIPA(for: record), "\(cleanup): the app isn't installed yet")
            try library.cleanUpAfterInstalling(app.id, cleanup)
            XCTAssertEqual(library.signedIPA(for: record) != nil, cleanup == .nothing || cleanup == .original, "\(cleanup)")
            XCTAssertEqual(library.app(app.id)?.history.count, cleanup == .everything ? nil : 1, "\(cleanup)")
        }
    }

    @MainActor
    func testInstalledAppsAreRememberedAndReplaced() async throws {
        let (library, app, _) = try await signedApp("installed")
        XCTAssertNil(library.app(app.id)?.installation)
        try library.setInstalled(app.id, as: "com.example.signed")
        let reloaded = LibraryManager(layout: try StorageLayout(root: folder.appendingPathComponent("installed")))
        XCTAssertEqual(reloaded.app(app.id)?.installation?.bundleIdentifier, "com.example.signed")

        let newer = try await reloaded.add(try await SigningTests.resigned(in: folder))
        XCTAssertNotEqual(newer.id, app.id)
        try reloaded.setInstalled(newer.id, as: "com.example.other")
        XCTAssertNotNil(reloaded.app(app.id)?.installation, "Another identifier replaces nothing")
        try reloaded.setInstalled(newer.id, as: "com.example.signed")
        XCTAssertNil(reloaded.app(app.id)?.installation, "iOS keeps one app per identifier")
        try reloaded.setInstalled(newer.id, as: nil)
        XCTAssertNil(reloaded.app(newer.id)?.installation)
    }

    /// The new fields are missing in files that earlier versions saved.
    @MainActor
    func testLibrariesOfEarlierVersionsStillOpen() async throws {
        let (_, app, _) = try await signedApp("old")
        let file = folder.appendingPathComponent("old/library.json")
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("installation") || text.contains("ppqSuffix"), "An unset field isn't written, so this file looks like an old one")
        let reloaded = LibraryManager(layout: try StorageLayout(root: folder.appendingPathComponent("old")))
        XCTAssertNil(reloaded.loadProblem)
        XCTAssertEqual(reloaded.app(app.id)?.history.count, 1)
    }

    /// A source may serve another file for the same version, for example after signing it again.
    @MainActor
    func testRestoringPutsAnotherFileOfTheSameVersionUnderTheRecord() async throws {
        let (library, app, _) = try await signedApp("restored")
        try library.setInstalled(app.id, as: "com.example.signed")
        let other = try await SigningTests.resigned(in: folder)
        let separate = try await library.add(other, restoring: app.id)
        XCTAssertNotEqual(separate.id, app.id, "The record still has its own file")
        try library.remove(separate.id, keepingRecord: false)

        try library.remove(app.id, keepingRecord: true)
        let restored = try await library.add(other, restoring: app.id)
        XCTAssertEqual(restored.id, app.id)
        XCTAssertNotEqual(restored.digest, app.digest)
        XCTAssertEqual(library.apps, [restored])
        XCTAssertNotNil(library.ipa(for: restored))
        XCTAssertNotNil(library.icon(for: restored))
        XCTAssertEqual(restored.history.count, 1)
        XCTAssertNotNil(restored.installation)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("restored/Imported").path).count, 1)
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
