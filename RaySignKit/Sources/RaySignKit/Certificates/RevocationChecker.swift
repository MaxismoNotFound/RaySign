import Foundation
import Security

public enum RevocationStatus: Sendable, Equatable {
    case notRevoked
    case revoked
    case unknown(String)
}

/// Asks Apple's servers whether a certificate was revoked. Runs only when the user asks, and sends
/// only the certificate's serial number and issuer, never the key.
public enum RevocationChecker {
    public static func check(_ certificate: Data) async -> RevocationStatus {
        guard let leaf = SecCertificateCreateWithData(nil, certificate as CFData),
              let revocation = SecPolicyCreateRevocation(kSecRevocationUseAnyAvailableMethod | kSecRevocationRequirePositiveResponse)
        else { return .unknown("The certificate couldn't be read.") }
        var trust: SecTrust?
        let policies = [SecPolicyCreateBasicX509(), revocation] as CFArray
        guard SecTrustCreateWithCertificates(leaf, policies, &trust) == errSecSuccess, let trust else {
            return .unknown("The certificate couldn't be checked.")
        }
        SecTrustSetNetworkFetchAllowed(trust, true)
        // Evaluation blocks on the network, so it stays off Swift's shared threads.
        let queue = DispatchQueue(label: "app.raysign.revocation")
        return await withCheckedContinuation { continuation in
            queue.async {
                let started = SecTrustEvaluateAsyncWithError(trust, queue) { _, trusted, error in
                    if trusted {
                        continuation.resume(returning: .notRevoked)
                    } else if let error, CFErrorGetCode(error) == Int(errSecCertificateRevoked) {
                        continuation.resume(returning: .revoked)
                    } else {
                        continuation.resume(returning: .unknown((error as Error?)?.localizedDescription ?? "No answer from the server."))
                    }
                }
                if started != errSecSuccess { continuation.resume(returning: .unknown("The check couldn't start.")) }
            }
        }
    }
}
