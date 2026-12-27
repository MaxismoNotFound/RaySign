import XCTest
@testable import RaySignKit

final class InstallLinkTests: XCTestCase {
    /// The addresses are nested, so a name with special characters must survive being read twice.
    func testNamesSurviveBothLayers() throws {
        let app = AppMetadata(bundleIdentifier: "app.raysign.sample", name: "A+B & Ünï=1", version: nil, build: "3", minimumOSVersion: nil, executable: "Sample")
        let manifest = try XCTUnwrap(InstallLink.manifest(for: app, ipa: "http://127.0.0.1:5000/a/app.ipa"))
        XCTAssertEqual(manifest.scheme, "https", "iOS refuses the list over an insecure address")
        XCTAssertFalse(manifest.absoluteString.contains("+"), "Servers read a plus sign as a space")
        XCTAssertEqual(try values(manifest), [
            "bundleid": "app.raysign.sample", "name": "A+B & Ünï=1", "version": "3", "fetchurl": "http://127.0.0.1:5000/a/app.ipa"
        ])

        let installer = try XCTUnwrap(InstallLink.installer(manifest: manifest))
        XCTAssertEqual(installer.scheme, "itms-services")
        XCTAssertEqual(try values(installer), ["action": "download-manifest", "url": manifest.absoluteString])
    }

    private func values(_ url: URL) throws -> [String: String] {
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
}
