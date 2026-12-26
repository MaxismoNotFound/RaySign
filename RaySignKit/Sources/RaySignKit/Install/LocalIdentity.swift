import CSigner
import Foundation
import Security

public enum InstallError: LocalizedError, Equatable {
    case identity(String)
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .identity(let reason): "The certificate for local installing couldn't be used. \(reason)"
        case .server(let reason): "The local install server couldn't start. \(reason)"
        }
    }
}

/// The certificate RaySign's own install server uses on this device. iOS installs apps only from a secure
/// address it trusts, so the user trusts `authority` once. Each device makes its own, and the authority's
/// key is destroyed at creation: it vouches for `localhost` here and can never issue anything else.
public struct LocalIdentity: Codable, Sendable {
    public static let host = "localhost"
    // Apple rejects server certificates that are valid for more than 825 days.
    private static let days = 820
    private static let account = "server"

    public let authority: Data
    private let p12: Data
    private let password: String

    /// The saved certificate, or a new one when there is none or it is about to expire.
    public static func current(in store: any SecretStore) throws -> LocalIdentity {
        do {
            let saved = try JSONDecoder().decode(LocalIdentity.self, from: store.read(account))
            if try saved.isValid(at: Date().addingTimeInterval(86_400)) { return saved }
        } catch SecretStoreError.notFound {
        } catch is DecodingError {}
        let new = try LocalIdentity()
        try store.save(JSONEncoder().encode(new), for: account)
        return new
    }

    init() throws {
        password = UUID().uuidString
        var container = rs_buffer(), certificate = rs_buffer()
        guard rs_local_identity_create(Self.host, Int32(Self.days), password, &container, &certificate) == RS_OK else {
            throw InstallError.identity(Bridge.lastError)
        }
        p12 = Bridge.take(&container)
        authority = Bridge.take(&certificate)
    }

    /// True once the user has installed the profile and switched on full trust for it.
    public func isTrustedByDevice() throws -> Bool { try evaluate(anchor: nil, at: Date()) }

    func isValid(at date: Date) throws -> Bool {
        guard let anchor = SecCertificateCreateWithData(nil, authority as CFData) else { return false }
        return try evaluate(anchor: anchor, at: date)
    }

    private func evaluate(anchor: SecCertificate?, at date: Date) throws -> Bool {
        let identity = try open()
        var certificate: SecCertificate?
        var trust: SecTrust?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate,
              SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, Self.host as CFString), &trust) == errSecSuccess, let trust
        else { throw InstallError.identity("iOS couldn't read it.") }
        if let anchor { SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) }
        SecTrustSetVerifyDate(trust, date as CFDate)
        SecTrustSetNetworkFetchAllowed(trust, false)
        return SecTrustEvaluateWithError(trust, nil)
    }

    func open() throws -> SecIdentity {
        var options: [CFString: Any] = [kSecImportExportPassphrase: password]
        // macOS would otherwise add the key to the login keychain. iOS never does.
        if #available(iOS 18, macOS 15, *) { options[kSecImportToMemoryOnly] = true }
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[CFString: Any]])?.first, let identity = first[kSecImportItemIdentity] else {
            throw InstallError.identity(SecCopyErrorMessageString(status, nil) as String? ?? "Code \(status).")
        }
        return identity as! SecIdentity // The key always holds this Core Foundation type.
    }

    /// The configuration profile that offers `authority` to iOS.
    public func trustProfile() throws -> Data {
        let identifier = "app.raysign.local-install"
        let certificate: [String: Any] = [
            "PayloadType": "com.apple.security.root", "PayloadVersion": 1,
            "PayloadIdentifier": identifier + ".certificate", "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": "RaySign Local Install", "PayloadContent": authority
        ]
        let profile: [String: Any] = [
            "PayloadType": "Configuration", "PayloadVersion": 1,
            "PayloadIdentifier": identifier, "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": "RaySign Local Install",
            "PayloadDescription": "Lets RaySign hand signed apps to iOS on this device. The certificate is valid only for localhost, was created on this device, and can't issue other certificates.",
            "PayloadContent": [certificate]
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }
}
