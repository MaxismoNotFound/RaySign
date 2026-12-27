import XCTest
@testable import RaySignKit

final class CertificateTests: TemporaryFolderTestCase {
    func testReadingACertificate() throws {
        let summary = try Fixture.identity().summary
        XCTAssertEqual(summary.commonName, "Apple Development: valid (\(Fixture.team))")
        XCTAssertEqual(summary.teamIdentifier, Fixture.team)
        XCTAssertEqual(summary.issuer, "RaySign Test CA")
        XCTAssertTrue(summary.allowsCodeSigning)
        XCTAssertFalse(summary.isAppleIssued, "A test authority must never count as Apple")
        XCTAssertEqual(summary.status(), .unusable)
        XCTAssertGreaterThan(summary.remainingLife(), 0.95)
    }

    func testOlderEncryptionStillOpens() throws {
        XCTAssertEqual(try Fixture.identity("legacy").summary, try Fixture.identity().summary)
    }

    func testPasswords() throws {
        let p12 = try Fixture.data("valid.p12")
        for wrong in ["", "wrong", "correct-horse "] {
            assertThrows(CertificateError.wrongPassword) { try SigningIdentity(p12: p12, password: wrong) }
        }
        XCTAssertNoThrow(try SigningIdentity(p12: Fixture.data("nopassword.p12"), password: ""))
        assertThrows(CertificateError.wrongPassword) { try SigningIdentity(p12: Fixture.data("nopassword.p12"), password: "x") }
        for file in ["accented.p12", "accented-legacy.p12"] {
            XCTAssertNoThrow(try SigningIdentity(p12: Fixture.data(file), password: "pàsswörd €"), file)
        }
    }

    func testFilesThatAreNotCertificates() throws {
        assertThrows(CertificateError.notPKCS12) { try SigningIdentity(p12: Data("hello".utf8), password: "") }
        assertThrows(CertificateError.notPKCS12) { try SigningIdentity(p12: Data(), password: "") }
        assertThrows(CertificateError.missingPrivateKey) { try Fixture.identity("nokey") }
    }

    func testExpiredAndUnsuitableCertificates() throws {
        let expired = try Fixture.identity("expired").summary
        XCTAssertLessThan(expired.validUntil, Date())
        XCTAssertEqual(expired.remainingLife(), 0)
        XCTAssertFalse(try Fixture.identity("nosign").summary.allowsCodeSigning)
    }

    func testStatusFollowsTheDate() {
        let start = Date(timeIntervalSince1970: 0), day = 86_400.0
        let summary = CertificateSummary(
            commonName: "", organization: nil, teamIdentifier: nil, issuer: nil, serialNumber: "", validFrom: start,
            validUntil: start + 365 * day, fingerprint: "", allowsCodeSigning: true, isAppleIssued: true
        )
        XCTAssertEqual(summary.status(at: start - 1), .notYetValid)
        XCTAssertEqual(summary.status(at: start + day), .valid)
        XCTAssertEqual(summary.status(at: start + 340 * day), .expiringSoon)
        XCTAssertEqual(summary.status(at: start + 365 * day), .expired)
    }

    // MARK: Storage

    @MainActor
    func testCertificatesPersistWithoutSecretsOnDisk() throws {
        let layout = try StorageLayout(root: folder), secrets = MemorySecretStore()
        let manager = CertificateManager(layout: layout, secrets: secrets)
        let record = try manager.add(p12: Fixture.data("valid.p12"), password: Fixture.password)
        try manager.add(p12: Fixture.data("other.p12"), password: Fixture.password)
        XCTAssertEqual(try manager.add(p12: Fixture.data("legacy.p12"), password: Fixture.password).id, record.id, "Same certificate, same entry")

        let reloaded = CertificateManager(layout: layout, secrets: secrets)
        XCTAssertEqual(reloaded.records.count, 2)
        XCTAssertEqual(try reloaded.identity(for: record.id).summary, record.summary)

        for case let url as URL in try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)) where !url.hasDirectoryPath {
            let data = try Data(contentsOf: url)
            XCTAssertNil(data.range(of: Data(Fixture.password.utf8)), "\(url.lastPathComponent) contains the password")
            XCTAssertNil(data.range(of: Data("p12".utf8)), "\(url.lastPathComponent) contains the certificate file")
        }

        try reloaded.remove(record.id)
        XCTAssertEqual(secrets.count, 1)
        assertThrows(SecretStoreError.notFound) { try reloaded.identity(for: record.id) }
    }

    @MainActor
    func testNicknames() throws {
        let layout = try StorageLayout(root: folder), secrets = MemorySecretStore()
        let manager = CertificateManager(layout: layout, secrets: secrets)
        let p12 = try Fixture.data("valid.p12")
        let id = try manager.add(p12: p12, password: Fixture.password, nickname: " Work ").id
        try manager.add(p12: p12, password: Fixture.password)
        XCTAssertEqual(CertificateManager(layout: layout, secrets: secrets).records.map(\.name), ["Work"], "Importing again keeps the nickname")
        try manager.rename(id, to: "Home")
        XCTAssertEqual(manager.records.map(\.name), ["Home"])
        try manager.rename(id, to: " ")
        XCTAssertEqual(manager.records.map(\.name), [manager.records[0].summary.commonName])
    }

    @MainActor
    func testCertificatesSavedBeforeNicknamesStillLoad() throws {
        let layout = try StorageLayout(root: folder), secrets = MemorySecretStore()
        try CertificateManager(layout: layout, secrets: secrets).add(p12: Fixture.data("valid.p12"), password: Fixture.password)
        XCTAssertFalse(try String(contentsOf: layout.certificates, encoding: .utf8).contains("nickname"), "Same format as before")
        let reloaded = CertificateManager(layout: layout, secrets: secrets)
        XCTAssertNil(reloaded.loadProblem)
        XCTAssertEqual(reloaded.records.count, 1)
    }

    @MainActor
    func testAProfileForAnotherCertificateStoresNothing() throws {
        let secrets = MemorySecretStore()
        let manager = CertificateManager(layout: try StorageLayout(root: folder), secrets: secrets)
        let p12 = try Fixture.data("valid.p12")
        assertThrows(CertificateError.notInProfile) {
            try manager.add(p12: p12, password: Fixture.password, profile: Fixture.profile("foreign"))
        }
        XCTAssertTrue(manager.records.isEmpty)
        XCTAssertEqual(secrets.count, 0)
        XCTAssertNoThrow(try manager.add(p12: p12, password: Fixture.password, profile: Fixture.profile("explicit")))
    }

    @MainActor
    func testAWrongPasswordStoresNothing() throws {
        let secrets = MemorySecretStore()
        let manager = CertificateManager(layout: try StorageLayout(root: folder), secrets: secrets)
        XCTAssertThrowsError(try manager.add(p12: Fixture.data("valid.p12"), password: "wrong"))
        XCTAssertTrue(manager.records.isEmpty)
        XCTAssertEqual(secrets.count, 0)
    }
}
