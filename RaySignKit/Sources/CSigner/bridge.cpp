#include "include/RaySignBridge.h"
#include "zlog_capture.h"

#include "common.h"
#include "openssl.h"
#include "macho.h"

#include <climits>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include <openssl/bn.h>
#include <openssl/cms.h>
#include <openssl/ec.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/pkcs12.h>
#include <openssl/provider.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>

namespace {

template <typename T, void (*Free)(T *)>
struct Deleter { void operator()(T *value) const { Free(value); } };

void FreeBio(BIO *bio) { BIO_free(bio); }
void FreeCertStack(STACK_OF(X509) *stack) { sk_X509_pop_free(stack, X509_free); }

using BioPtr = std::unique_ptr<BIO, Deleter<BIO, FreeBio>>;
using X509Ptr = std::unique_ptr<X509, Deleter<X509, X509_free>>;
using CmsPtr = std::unique_ptr<CMS_ContentInfo, Deleter<CMS_ContentInfo, CMS_ContentInfo_free>>;
using KeyPtr = std::unique_ptr<EVP_PKEY, Deleter<EVP_PKEY, EVP_PKEY_free>>;
using P12Ptr = std::unique_ptr<PKCS12, Deleter<PKCS12, PKCS12_free>>;
using CertStackPtr = std::unique_ptr<STACK_OF(X509), Deleter<STACK_OF(X509), FreeCertStack>>;

void Prepare()
{
    static std::once_flag once;
    std::call_once(once, [] {
        // Loading any provider by name turns off the implicit default, so load both.
        // "legacy" is needed for the RC2/3DES containers that Keychain Access exports.
        OSSL_PROVIDER_load(nullptr, "default");
        OSSL_PROVIDER_load(nullptr, "legacy");
    });
    ERR_clear_error();
    rs_error_text().clear();
}

rs_status Fail(rs_status status, const char *message)
{
    std::string text = message;
    if (unsigned long code = ERR_peek_last_error()) {
        if (const char *reason = ERR_reason_error_string(code)) {
            text += " (";
            text += reason;
            text += ")";
        }
    }
    std::string &captured = rs_error_text();
    captured = captured.empty() ? text : text + ": " + captured;
    ERR_clear_error();
    return status;
}

BioPtr Reader(const uint8_t *bytes, size_t length)
{
    if (!bytes || length == 0 || length > INT_MAX) return nullptr;
    return BioPtr(BIO_new_mem_buf(bytes, static_cast<int>(length)));
}

bool Copy(const void *bytes, size_t length, rs_buffer *out)
{
    out->bytes = static_cast<uint8_t *>(malloc(length ? length : 1));
    if (!out->bytes) return false;
    if (length) memcpy(out->bytes, bytes, length);
    out->length = length;
    return true;
}

bool CopyCertificate(X509 *certificate, rs_buffer *out)
{
    unsigned char *der = nullptr;
    int length = i2d_X509(certificate, &der);
    if (length <= 0) return false;
    bool copied = Copy(der, static_cast<size_t>(length), out);
    OPENSSL_free(der);
    return copied;
}

char *NameEntry(const X509_NAME *name, int nid)
{
    int index = X509_NAME_get_index_by_NID(name, nid, -1);
    if (index < 0) return nullptr;
    const ASN1_STRING *value = X509_NAME_ENTRY_get_data(X509_NAME_get_entry(name, index));
    unsigned char *utf8 = nullptr;
    int length = ASN1_STRING_to_UTF8(&utf8, value);
    if (length < 0) return nullptr;
    char *copy = static_cast<char *>(malloc(static_cast<size_t>(length) + 1));
    if (copy) {
        memcpy(copy, utf8, static_cast<size_t>(length));
        copy[length] = 0;
    }
    OPENSSL_free(utf8);
    return copy;
}

bool EpochSeconds(const ASN1_TIME *time, int64_t *out)
{
    struct tm parts = {};
    if (!time || ASN1_TIME_to_tm(time, &parts) != 1) return false;
    *out = static_cast<int64_t>(timegm(&parts));
    return true;
}

X509Ptr ReadPEM(const char *pem)
{
    BioPtr bio(BIO_new_mem_buf(pem, -1));
    return X509Ptr(bio ? PEM_read_bio_X509(bio.get(), nullptr, nullptr, nullptr) : nullptr);
}

// Expiry is reported separately, so this only answers "did Apple issue it?".
bool ChainsToApple(X509 *leaf, const STACK_OF(X509) *extra)
{
    X509_STORE *store = X509_STORE_new();
    X509_STORE_CTX *context = X509_STORE_CTX_new();
    CertStackPtr untrusted(sk_X509_new_null());
    bool trusted = false;
    if (store && context && untrusted) {
        for (const char *pem : { ZSignAsset::s_szAppleRootCACert, ZSignAsset::s_szAppleRootCACertG3 }) {
            if (X509Ptr root = ReadPEM(pem)) X509_STORE_add_cert(store, root.get());
        }
        const char *intermediates[] = {
            ZSignAsset::s_szAppleDevCACert, ZSignAsset::s_szAppleDevCACertG2, ZSignAsset::s_szAppleDevCACertG3,
            ZSignAsset::s_szAppleDevCACertG4, ZSignAsset::s_szAppleDevCACertG5, ZSignAsset::s_szAppleDevCACertG6,
            ZSignAsset::s_szAppleDevCACertG7, ZSignAsset::s_szAppleDevCACertG8
        };
        for (const char *pem : intermediates) {
            X509Ptr certificate = ReadPEM(pem);
            if (certificate && sk_X509_push(untrusted.get(), certificate.get())) certificate.release();
        }
        for (int i = 0; extra && i < sk_X509_num(extra); i++) {
            X509 *certificate = sk_X509_value(extra, i);
            if (X509_up_ref(certificate) && !sk_X509_push(untrusted.get(), certificate)) X509_free(certificate);
        }
        if (X509_STORE_CTX_init(context, store, leaf, untrusted.get()) == 1) {
            // Apple marks its private extensions critical; OpenSSL does not know them.
            X509_STORE_CTX_set_flags(context, X509_V_FLAG_NO_CHECK_TIME | X509_V_FLAG_IGNORE_CRITICAL);
            trusted = X509_verify_cert(context) == 1;
        }
    }
    X509_STORE_CTX_free(context);
    X509_STORE_free(store);
    ERR_clear_error();
    return trusted;
}

struct Extension { int nid; std::string value; };

// Signs `subject` with `issuerKey`. Without an issuer the certificate signs itself.
X509Ptr Issue(const char *name, EVP_PKEY *subject, X509 *issuer, EVP_PKEY *issuerKey, int days,
              const std::vector<Extension> &extensions)
{
    X509Ptr certificate(X509_new());
    std::unique_ptr<BIGNUM, Deleter<BIGNUM, BN_free>> serial(BN_new());
    X509 *raw = certificate.get();
    if (!raw || !serial || X509_set_version(raw, 2) != 1 ||
        BN_rand(serial.get(), 127, BN_RAND_TOP_ONE, BN_RAND_BOTTOM_ANY) != 1 ||
        !BN_to_ASN1_INTEGER(serial.get(), X509_get_serialNumber(raw)) ||
        // A day of slack, in case the clock is corrected backwards.
        !X509_gmtime_adj(X509_getm_notBefore(raw), -86400L) ||
        !X509_gmtime_adj(X509_getm_notAfter(raw), 86400L * days) ||
        X509_set_pubkey(raw, subject) != 1 ||
        X509_NAME_add_entry_by_txt(X509_get_subject_name(raw), "CN", MBSTRING_UTF8,
                                   reinterpret_cast<const unsigned char *>(name), -1, -1, 0) != 1 ||
        X509_set_issuer_name(raw, X509_get_subject_name(issuer ? issuer : raw)) != 1) return nullptr;

    X509V3_CTX context;
    X509V3_set_ctx(&context, issuer ? issuer : raw, raw, nullptr, nullptr, 0);
    for (const Extension &item : extensions) {
        X509_EXTENSION *extension = X509V3_EXT_conf_nid(nullptr, &context, item.nid, item.value.c_str());
        bool added = extension && X509_add_ext(raw, extension, -1) == 1;
        X509_EXTENSION_free(extension);
        if (!added) return nullptr;
    }
    return X509_sign(raw, issuerKey, EVP_sha256()) > 0 ? std::move(certificate) : nullptr;
}

} // namespace

struct rs_identity {
    EVP_PKEY *key = nullptr;
    X509 *certificate = nullptr;
    STACK_OF(X509) *chain = nullptr;
};

extern "C" {

const char *rs_last_error(void) { return rs_error_text().c_str(); }

void rs_buffer_free(rs_buffer *buffer)
{
    if (!buffer) return;
    free(buffer->bytes);
    buffer->bytes = nullptr;
    buffer->length = 0;
}

void rs_identity_close(rs_identity *identity)
{
    if (!identity) return;
    EVP_PKEY_free(identity->key);
    X509_free(identity->certificate);
    sk_X509_pop_free(identity->chain, X509_free);
    delete identity;
}

rs_status rs_identity_open(const uint8_t *bytes, size_t length, const char *password, rs_identity **out)
{
    Prepare();
    *out = nullptr;
    BioPtr bio = Reader(bytes, length);
    if (!bio) return Fail(RS_MALFORMED, "The file is empty or too large");
    P12Ptr p12(d2i_PKCS12_bio(bio.get(), nullptr));
    if (!p12) return Fail(RS_MALFORMED, "The file is not a PKCS#12 container");

    // An empty password can be encoded in two ways.
    const char *effective = password ? password : "";
    if (PKCS12_mac_present(p12.get()) && PKCS12_verify_mac(p12.get(), effective, -1) != 1) {
        if (*effective != 0 || PKCS12_verify_mac(p12.get(), nullptr, 0) != 1) {
            return Fail(RS_BAD_PASSWORD, "The password is incorrect");
        }
        effective = nullptr;
    }

    std::unique_ptr<rs_identity, Deleter<rs_identity, rs_identity_close>> identity(new rs_identity());
    if (PKCS12_parse(p12.get(), effective, &identity->key, &identity->certificate, &identity->chain) != 1) {
        return Fail(RS_FAILED, "The container could not be decrypted");
    }
    if (!identity->key) return Fail(RS_NO_PRIVATE_KEY, "The container has no private key");
    if (!identity->certificate) return Fail(RS_NO_CERTIFICATE, "The container has no certificate for its private key");
    if (X509_check_private_key(identity->certificate, identity->key) != 1) {
        return Fail(RS_KEY_MISMATCH, "The private key does not belong to the certificate");
    }
    *out = identity.release();
    return RS_OK;
}

rs_status rs_identity_copy_certificate(const rs_identity *identity, rs_buffer *der)
{
    Prepare();
    return CopyCertificate(identity->certificate, der) ? RS_OK : Fail(RS_FAILED, "The certificate could not be encoded");
}

bool rs_identity_is_apple_issued(const rs_identity *identity)
{
    Prepare();
    return ChainsToApple(identity->certificate, identity->chain);
}

rs_status rs_certificate_read(const uint8_t *bytes, size_t length, rs_certificate_info *out)
{
    Prepare();
    *out = {};
    BioPtr bio = Reader(bytes, length);
    X509Ptr certificate(bio ? d2i_X509_bio(bio.get(), nullptr) : nullptr);
    if (!certificate) return Fail(RS_MALFORMED, "The certificate is not valid DER");

    if (!EpochSeconds(X509_get0_notBefore(certificate.get()), &out->not_before) ||
        !EpochSeconds(X509_get0_notAfter(certificate.get()), &out->not_after)) {
        return Fail(RS_MALFORMED, "The certificate has no valid dates");
    }
    const X509_NAME *subject = X509_get_subject_name(certificate.get());
    out->common_name = NameEntry(subject, NID_commonName);
    out->organization = NameEntry(subject, NID_organizationName);
    out->organizational_unit = NameEntry(subject, NID_organizationalUnitName);
    out->issuer_common_name = NameEntry(X509_get_issuer_name(certificate.get()), NID_commonName);
    if (BIGNUM *serial = ASN1_INTEGER_to_BN(X509_get0_serialNumber(certificate.get()), nullptr)) {
        if (char *hex = BN_bn2hex(serial)) {
            out->serial_number = strdup(hex);
            OPENSSL_free(hex);
        }
        BN_free(serial);
    }
    out->allows_code_signing = (X509_get_extension_flags(certificate.get()) & EXFLAG_XKUSAGE) &&
                               (X509_get_extended_key_usage(certificate.get()) & XKU_CODE_SIGN);
    return RS_OK;
}

void rs_certificate_info_free(rs_certificate_info *info)
{
    if (!info) return;
    free(info->common_name);
    free(info->organization);
    free(info->organizational_unit);
    free(info->issuer_common_name);
    free(info->serial_number);
    *info = {};
}

rs_status rs_local_identity_create(const char *host, int days, const char *password, rs_buffer *p12Out, rs_buffer *authorityDer)
{
    Prepare();
    const std::string dns = std::string("DNS:") + host;
    KeyPtr authorityKey(EVP_EC_gen("P-256")), serverKey(EVP_EC_gen("P-256"));
    if (!authorityKey || !serverKey) return Fail(RS_FAILED, "The keys could not be created");

    X509Ptr authority = Issue("RaySign Local Install", authorityKey.get(), nullptr, authorityKey.get(), days, {
        { NID_basic_constraints, "critical,CA:TRUE,pathlen:0" },
        { NID_key_usage, "critical,keyCertSign" },
        { NID_name_constraints, "critical,permitted;" + dns },
        { NID_subject_key_identifier, "hash" }
    });
    X509Ptr server = authority ? Issue(host, serverKey.get(), authority.get(), authorityKey.get(), days, {
        { NID_basic_constraints, "critical,CA:FALSE" },
        { NID_key_usage, "critical,digitalSignature" },
        { NID_ext_key_usage, "serverAuth" },
        { NID_subject_alt_name, dns },
        { NID_subject_key_identifier, "hash" },
        { NID_authority_key_identifier, "keyid:always" }
    }) : nullptr;
    authorityKey.reset();
    if (!server) return Fail(RS_FAILED, "The certificate could not be created");

    // SecPKCS12Import doesn't read OpenSSL's newer defaults on every iOS version. The container never
    // leaves the Keychain, so its own encryption doesn't have to protect anything.
    const int cipher = NID_pbe_WithSHA1And3_Key_TripleDES_CBC;
    P12Ptr p12(PKCS12_create(password, "RaySign", serverKey.get(), server.get(), nullptr, cipher, cipher, 2048, -1, 0));
    if (!p12 || PKCS12_set_mac(p12.get(), password, -1, nullptr, 0, 2048, EVP_sha1()) != 1) {
        return Fail(RS_FAILED, "The certificate could not be stored");
    }
    unsigned char *bytes = nullptr;
    int length = i2d_PKCS12(p12.get(), &bytes);
    bool copied = length > 0 && Copy(bytes, static_cast<size_t>(length), p12Out);
    OPENSSL_free(bytes);
    if (!copied) return Fail(RS_FAILED, "The certificate could not be encoded");
    if (!CopyCertificate(authority.get(), authorityDer)) {
        rs_buffer_free(p12Out);
        return Fail(RS_FAILED, "The certificate could not be encoded");
    }
    return RS_OK;
}

rs_status rs_cms_verify(const uint8_t *bytes, size_t length,
                        const uint8_t *detached, size_t detachedLength,
                        rs_buffer *content, rs_buffer *signerDer, bool *appleTrusted)
{
    Prepare();
    BioPtr bio = Reader(bytes, length);
    CmsPtr cms(bio ? d2i_CMS_bio(bio.get(), nullptr) : nullptr);
    if (!cms) return Fail(RS_MALFORMED, "The file is not a signed message");

    BioPtr input;
    if (detached) {
        input = Reader(detached, detachedLength);
        if (!input) return Fail(RS_MALFORMED, "The signed content is empty");
    }
    BioPtr output(BIO_new(BIO_s_mem()));
    // The certificate chain is judged below with Apple's roots, not OpenSSL's default store.
    if (CMS_verify(cms.get(), nullptr, nullptr, input.get(), output.get(), CMS_NO_SIGNER_CERT_VERIFY | CMS_BINARY) != 1) {
        return Fail(RS_BAD_SIGNATURE, "The signature is not valid");
    }

    STACK_OF(X509) *signers = CMS_get0_signers(cms.get());
    X509 *signer = signers && sk_X509_num(signers) > 0 ? sk_X509_value(signers, 0) : nullptr;
    rs_status status = signer ? RS_OK : Fail(RS_BAD_SIGNATURE, "The signature names no signer");
    if (status == RS_OK && appleTrusted) {
        CertStackPtr embedded(CMS_get1_certs(cms.get()));
        *appleTrusted = ChainsToApple(signer, embedded.get());
    }
    if (status == RS_OK && signerDer && !CopyCertificate(signer, signerDer)) {
        status = Fail(RS_FAILED, "The signer could not be encoded");
    }
    if (status == RS_OK && content) {
        char *data = nullptr;
        long size = BIO_get_mem_data(output.get(), &data);
        if (size < 0 || !Copy(data, static_cast<size_t>(size), content)) {
            if (signerDer) rs_buffer_free(signerDer);
            status = Fail(RS_FAILED, "The content could not be copied");
        }
    }
    sk_X509_free(signers);
    return status;
}

rs_status rs_cms_copy_signed_attribute(const uint8_t *bytes, size_t length, const char *oid, rs_buffer *out)
{
    Prepare();
    BioPtr bio = Reader(bytes, length);
    CmsPtr cms(bio ? d2i_CMS_bio(bio.get(), nullptr) : nullptr);
    if (!cms) return Fail(RS_MALFORMED, "The file is not a signed message");
    STACK_OF(CMS_SignerInfo) *signers = CMS_get0_SignerInfos(cms.get());
    if (!signers || sk_CMS_SignerInfo_num(signers) < 1) return Fail(RS_MALFORMED, "The message has no signer");

    std::unique_ptr<ASN1_OBJECT, Deleter<ASN1_OBJECT, ASN1_OBJECT_free>> object(OBJ_txt2obj(oid, 1));
    const ASN1_OCTET_STRING *value = object
        ? static_cast<const ASN1_OCTET_STRING *>(CMS_signed_get0_data_by_OBJ(
              sk_CMS_SignerInfo_value(signers, 0), object.get(), -3, V_ASN1_OCTET_STRING))
        : nullptr;
    if (!value) return Fail(RS_FAILED, "The signed attribute is missing");
    return Copy(ASN1_STRING_get0_data(value), static_cast<size_t>(ASN1_STRING_length(value)), out)
        ? RS_OK : Fail(RS_FAILED, "Out of memory");
}

rs_status rs_macho_sign(const rs_identity *identity, const rs_sign_request *request)
{
    // Zsign keeps a process-wide table of mapped files.
    static std::mutex mutex;
    std::lock_guard<std::mutex> lock(mutex);
    Prepare();

    ZSignAsset asset;
    asset.m_evpPKey = identity->key;
    asset.m_x509Cert = identity->certificate;
    asset.m_caCerts = identity->chain;
    asset.m_strTeamId = request->team_identifier ? request->team_identifier : "";
    if (char *name = NameEntry(X509_get_subject_name(identity->certificate), NID_commonName)) {
        asset.m_strSubjectCN = name;
        free(name);
    }
    if (request->entitlements_length > 0) {
        asset.m_strEntitleData.assign(reinterpret_cast<const char *>(request->entitlements), request->entitlements_length);
    }

    std::string infoSHA1, infoSHA256, resources;
    if (request->info_plist_length > 0) {
        std::string info(reinterpret_cast<const char *>(request->info_plist), request->info_plist_length);
        ZSHA::SHA(info, infoSHA1, infoSHA256);
    }
    if (request->code_resources_length > 0) {
        resources.assign(reinterpret_cast<const char *>(request->code_resources), request->code_resources_length);
    }

    ZMachO binary;
    if (!binary.Init(request->path)) return Fail(RS_MALFORMED, "The binary could not be opened for signing");
    std::string bundleIdentifier = request->bundle_identifier ? request->bundle_identifier : "";
    if (!binary.Sign(&asset, true, bundleIdentifier, infoSHA1, infoSHA256, resources)) {
        binary.Free();
        return Fail(RS_FAILED, "The binary could not be signed");
    }
    return RS_OK;
}

} // extern "C"
