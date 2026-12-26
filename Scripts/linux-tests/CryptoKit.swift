// The part of CryptoKit that RaySignKit uses, on top of OpenSSL.
import Foundation
import OpenSSL

public class EVPDigest {
    private let context = EVP_MD_CTX_new()
    init(_ type: OpaquePointer?) { precondition(EVP_DigestInit_ex(context, type, nil) == 1) }
    deinit { EVP_MD_CTX_free(context) }

    public func update(data: Data) {
        data.withUnsafeBytes { precondition(EVP_DigestUpdate(context, $0.baseAddress, $0.count) == 1) }
    }
    public func finalize() -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(EVP_MAX_MD_SIZE)), length: UInt32 = 0
        precondition(EVP_DigestFinal_ex(context, &digest, &length) == 1)
        return Array(digest.prefix(Int(length)))
    }
}

public final class SHA256: EVPDigest {
    public init() { super.init(EVP_sha256()) }
    public static func hash(data: Data) -> [UInt8] { let digest = SHA256(); digest.update(data: data); return digest.finalize() }
}

public enum Insecure {
    public final class SHA1: EVPDigest {
        public init() { super.init(EVP_sha1()) }
        public static func hash(data: Data) -> [UInt8] { let digest = SHA1(); digest.update(data: data); return digest.finalize() }
    }
}
