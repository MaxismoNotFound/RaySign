import CSigner
import Foundation

public enum CertificateError: LocalizedError, Equatable {
    case notPKCS12
    case wrongPassword
    case missingPrivateKey
    case missingCertificate
    case keyMismatch
    case notInProfile
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .notPKCS12: "This isn't a valid .p12 certificate file."
        case .wrongPassword: "The password is incorrect."
        case .missingPrivateKey: "This file has a certificate but no private key. Export it again with the key included."
        case .missingCertificate: "This file has a private key but no matching certificate."
        case .keyMismatch: "The private key doesn't belong to the certificate."
        case .notInProfile: "This provisioning profile doesn't include the certificate."
        case .unreadable(let reason): "The certificate couldn't be read. \(reason)"
        }
    }
}

/// Facts shown to the user and used for validation. Contains nothing secret.
public struct CertificateSummary: Codable, Hashable, Sendable {
    public let commonName: String
    public let organization: String?
    /// The organizational unit, which Apple sets to the team identifier.
    public let teamIdentifier: String?
    public let issuer: String?
    public let serialNumber: String
    public let validFrom: Date
    public let validUntil: Date
    public let fingerprint: String
    public let allowsCodeSigning: Bool
    public let isAppleIssued: Bool

    public enum Status: Sendable { case valid, expiringSoon, expired, notYetValid, unusable }

    public func status(at date: Date = Date()) -> Status {
        if !allowsCodeSigning || !isAppleIssued { return .unusable }
        if date >= validUntil { return .expired }
        if date < validFrom { return .notYetValid }
        return validUntil.timeIntervalSince(date) < 30 * 86_400 ? .expiringSoon : .valid
    }

    /// Remaining share of the certificate's life, from 0 to 1.
    public func remainingLife(at date: Date = Date()) -> Double {
        let total = validUntil.timeIntervalSince(validFrom)
        guard total > 0 else { return 0 }
        return min(max(validUntil.timeIntervalSince(date) / total, 0), 1)
    }
}

/// A decrypted certificate and private key. The key lives only in memory and is freed with this object.
public final class SigningIdentity: @unchecked Sendable {
    // Read-only after init; the signing core serializes its own use of it.
    let handle: OpaquePointer
    public let certificate: Data
    public let summary: CertificateSummary

    public init(p12: Data, password: String) throws {
        var handle: OpaquePointer?
        let status = p12.withUnsafeBytes { raw in
            rs_identity_open(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, password, &handle)
        }
        guard status == RS_OK, let handle else { throw Self.error(for: status) }
        do {
            var der = rs_buffer()
            guard rs_identity_copy_certificate(handle, &der) == RS_OK else { throw Self.error(for: RS_FAILED) }
            certificate = Bridge.take(&der)
            summary = try CertificateReader.summary(of: certificate, isAppleIssued: rs_identity_is_apple_issued(handle))
            self.handle = handle
        } catch {
            rs_identity_close(handle)
            throw error
        }
    }

    deinit { rs_identity_close(handle) }

    private static func error(for status: rs_status) -> CertificateError {
        switch status {
        case RS_MALFORMED: .notPKCS12
        case RS_BAD_PASSWORD: .wrongPassword
        case RS_NO_PRIVATE_KEY: .missingPrivateKey
        case RS_NO_CERTIFICATE: .missingCertificate
        case RS_KEY_MISMATCH: .keyMismatch
        default: .unreadable(Bridge.lastError)
        }
    }
}

enum CertificateReader {
    static func summary(of der: Data, isAppleIssued: Bool) throws -> CertificateSummary {
        var info = rs_certificate_info()
        let status = der.withUnsafeBytes { raw in
            rs_certificate_read(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &info)
        }
        guard status == RS_OK else { throw CertificateError.unreadable(Bridge.lastError) }
        defer { rs_certificate_info_free(&info) }
        func text(_ pointer: UnsafeMutablePointer<CChar>?) -> String? { pointer.map { String(cString: $0) } }
        return CertificateSummary(
            commonName: text(info.common_name) ?? "Unnamed certificate",
            organization: text(info.organization),
            teamIdentifier: text(info.organizational_unit),
            issuer: text(info.issuer_common_name),
            serialNumber: text(info.serial_number) ?? "",
            validFrom: Date(timeIntervalSince1970: TimeInterval(info.not_before)),
            validUntil: Date(timeIntervalSince1970: TimeInterval(info.not_after)),
            fingerprint: der.sha256Hex,
            allowsCodeSigning: info.allows_code_signing,
            isAppleIssued: isAppleIssued
        )
    }
}

enum Bridge {
    static var lastError: String { String(cString: rs_last_error()) }

    static func take(_ buffer: inout rs_buffer) -> Data {
        defer { rs_buffer_free(&buffer) }
        guard let bytes = buffer.bytes else { return Data() }
        return Data(bytes: bytes, count: buffer.length)
    }

    struct VerifiedMessage {
        let content: Data
        let signer: Data
        let isAppleTrusted: Bool
    }

    /// Returns nil when the signature is invalid.
    static func verifyCMS(_ message: Data, detached: Data? = nil) -> VerifiedMessage? {
        var content = rs_buffer(), signer = rs_buffer(), trusted = false
        let status = message.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let detached else {
                return rs_cms_verify(bytes.baseAddress, bytes.count, nil, 0, &content, &signer, &trusted)
            }
            return detached.withUnsafeBytes { body in
                rs_cms_verify(bytes.baseAddress, bytes.count, body.bindMemory(to: UInt8.self).baseAddress, body.count,
                              &content, &signer, &trusted)
            }
        }
        guard status == RS_OK else { return nil }
        return VerifiedMessage(content: take(&content), signer: take(&signer), isAppleTrusted: trusted)
    }

    static func signedAttribute(_ oid: String, of message: Data) -> Data? {
        var value = rs_buffer()
        let status = message.withUnsafeBytes { raw in
            rs_cms_copy_signed_attribute(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, oid, &value)
        }
        return status == RS_OK ? take(&value) : nil
    }

    static func sign(
        _ url: URL, identity: SigningIdentity, team: String, bundleIdentifier: String?,
        entitlements: Data, infoPlist: Data, codeResources: Data
    ) throws {
        let status = entitlements.withUnsafeBytes { entitlements in
            infoPlist.withUnsafeBytes { info in
                codeResources.withUnsafeBytes { resources in
                    url.path.withCString { path in
                        team.withCString { team in
                            withOptionalCString(bundleIdentifier) { identifier in
                                var request = rs_sign_request(
                                    path: path, team_identifier: team, bundle_identifier: identifier,
                                    entitlements: entitlements.bindMemory(to: UInt8.self).baseAddress,
                                    entitlements_length: entitlements.count,
                                    info_plist: info.bindMemory(to: UInt8.self).baseAddress,
                                    info_plist_length: info.count,
                                    code_resources: resources.bindMemory(to: UInt8.self).baseAddress,
                                    code_resources_length: resources.count
                                )
                                return rs_macho_sign(identity.handle, &request)
                            }
                        }
                    }
                }
            }
        }
        guard status == RS_OK else { throw SigningError.signingFailed(file: url.lastPathComponent, reason: lastError) }
    }

    private static func withOptionalCString<T>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
        guard let string else { return body(nil) }
        return string.withCString { body($0) }
    }
}
