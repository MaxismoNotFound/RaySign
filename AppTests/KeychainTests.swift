import RaySignKit
import Security
import XCTest

/// Runs inside the app, because the Keychain is only available to a real app.
final class KeychainTests: XCTestCase {
    private let service = "app.raysign.tests"

    func testSecretsRoundTripAndStayOnThisDevice() throws {
        let store = KeychainSecretStore(service: service)
        defer { try? store.delete("a") }
        try store.save(Data("one".utf8), for: "a")
        try store.save(Data("two".utf8), for: "a")
        XCTAssertEqual(try store.read("a"), Data("two".utf8))

        var result: CFTypeRef?
        let query = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "a", kSecReturnAttributes: true] as [CFString: Any]
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [CFString: Any])
        XCTAssertEqual(attributes[kSecAttrAccessible] as? String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable] as? Bool, true)

        try store.delete("a")
        try store.delete("a")
        XCTAssertThrowsError(try store.read("a")) { XCTAssertEqual($0 as? SecretStoreError, .notFound) }
    }
}
