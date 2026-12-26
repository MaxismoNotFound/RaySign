import Security
import XCTest
@testable import RaySignKit

final class InstallTests: TemporaryFolderTestCase {
    /// Trusts one authority for one test, the way iOS does after the user installed the profile.
    private final class Trusting: NSObject, URLSessionDelegate {
        let authority: Data
        init(_ authority: Data) { self.authority = authority }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard let trust = challenge.protectionSpace.serverTrust, let anchor = SecCertificateCreateWithData(nil, authority as CFData) else { return (.cancelAuthenticationChallenge, nil) }
            SecTrustSetAnchorCertificates(trust, [anchor] as CFArray)
            return SecTrustEvaluateWithError(trust, nil) ? (.useCredential, URLCredential(trust: trust)) : (.cancelAuthenticationChallenge, nil)
        }
    }

    private let metadata = AppMetadata(bundleIdentifier: "app.raysign.sample", name: "A & B", version: "1.2", build: "3", minimumOSVersion: nil, executable: "Sample")

    func testCertificateIsLimitedToThisDevice() throws {
        let identity = try LocalIdentity()
        XCTAssertTrue(try identity.isValid(at: Date()))
        XCTAssertFalse(try identity.isTrustedByDevice(), "Nothing is trusted before the user agrees")
        XCTAssertFalse(try identity.isValid(at: Date().addingTimeInterval(821 * 86_400)))

        let other = try LocalIdentity()
        XCTAssertNotEqual(identity.authority, other.authority)

        let profile = try XCTUnwrap(PropertyListSerialization.propertyList(from: identity.trustProfile(), format: nil) as? [String: Any])
        let payload = try XCTUnwrap((profile["PayloadContent"] as? [[String: Any]])?.first)
        XCTAssertEqual(payload["PayloadType"] as? String, "com.apple.security.root")
        XCTAssertEqual(payload["PayloadContent"] as? Data, identity.authority)
    }

    func testCertificateIsKeptAndReplacedWhenDamaged() throws {
        let store = MemorySecretStore()
        let first = try LocalIdentity.current(in: store)
        XCTAssertEqual(try LocalIdentity.current(in: store).authority, first.authority)
        try store.save(Data("damaged".utf8), for: "server")
        XCTAssertNotEqual(try LocalIdentity.current(in: store).authority, first.authority)
    }

    func testServesManifestAndIPAOverTrustedHTTPS() async throws {
        let content = Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let ipa = try write(content, "app.ipa")
        let identity = try LocalIdentity()
        let finished = expectation(description: "The whole IPA was sent")
        let install = try await AppInstall(ipa: ipa, app: metadata, icon: nil, identity: identity) { if $0 == 1 { finished.fulfill() } }
        defer { install.stop() }

        XCTAssertEqual(install.installerURL.scheme, "itms-services")
        let query = URLComponents(url: install.installerURL, resolvingAgainstBaseURL: false)?.queryItems
        let address = try XCTUnwrap(query?.first { $0.name == "url" }?.value.flatMap(URL.init(string:)))
        XCTAssertEqual(address.host, "localhost")

        let session = URLSession(configuration: .ephemeral, delegate: Trusting(identity.authority), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let manifest = try PropertyListSerialization.propertyList(from: await session.data(from: address).0, format: nil) as? [String: Any]
        let item = try XCTUnwrap((manifest?["items"] as? [[String: Any]])?.first)
        XCTAssertEqual((item["metadata"] as? [String: String])?["title"], "A & B")
        XCTAssertEqual((item["metadata"] as? [String: String])?["bundle-identifier"], "app.raysign.sample")
        let package = try XCTUnwrap((item["assets"] as? [[String: String]])?.first?["url"].flatMap(URL.init(string:)))

        let (body, _) = try await session.data(from: package)
        XCTAssertEqual(body, content)
        await fulfillment(of: [finished], timeout: 10)

        var partial = URLRequest(url: package)
        partial.setValue("bytes=300000-300009", forHTTPHeaderField: "Range")
        let (piece, response) = try await session.data(for: partial)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual(piece, content[300_000..<300_010])

        let (_, missing) = try await session.data(from: address.deletingLastPathComponent().appendingPathComponent("other"))
        XCTAssertEqual((missing as? HTTPURLResponse)?.statusCode, 404)
    }

    func testUntrustedDevicesRefuseTheServer() async throws {
        let install = try await AppInstall(ipa: write(Data([1]), "app.ipa"), app: metadata, icon: nil, identity: LocalIdentity()) { _ in }
        defer { install.stop() }
        let address = try XCTUnwrap(URLComponents(url: install.installerURL, resolvingAgainstBaseURL: false)?.queryItems?.last?.value.flatMap(URL.init(string:)))
        do {
            _ = try await URLSession.shared.data(from: address)
            XCTFail("An untrusted certificate was accepted")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .serverCertificateUntrusted)
        }
    }

    func testProfileIsServedForSafari() async throws {
        let identity = try LocalIdentity()
        let offer = try await TrustProfileOffer(identity)
        defer { offer.stop() }
        let (data, response) = try await URLSession.shared.data(from: offer.url)
        XCTAssertEqual(response.mimeType, "application/x-apple-aspen-config")
        XCTAssertNotNil(data.range(of: Data(identity.authority.base64EncodedString().prefix(40).utf8)))
    }

    func testRanges() {
        XCTAssertEqual(InstallServer.range(" bytes=0-", size: 10), 0..<10)
        XCTAssertEqual(InstallServer.range("bytes=2-4", size: 10), 2..<5)
        XCTAssertEqual(InstallServer.range("bytes=8-99", size: 10), 8..<10)
        XCTAssertEqual(InstallServer.range("bytes=-3", size: 10), 7..<10)
        for bad in ["bytes=10-", "bytes=4-2", "bytes=-0", "bytes=-", "bytes=0-1,3-4", "items=0-1", "bytes=a-b", "bytes=--1"] {
            XCTAssertNil(InstallServer.range(bad, size: 10), bad)
        }
    }
}
