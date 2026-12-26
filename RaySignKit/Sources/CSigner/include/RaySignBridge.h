#ifndef RAYSIGN_BRIDGE_H
#define RAYSIGN_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    RS_OK = 0,
    RS_MALFORMED = 1,
    RS_BAD_PASSWORD = 2,
    RS_NO_PRIVATE_KEY = 3,
    RS_NO_CERTIFICATE = 4,
    RS_KEY_MISMATCH = 5,
    RS_BAD_SIGNATURE = 6,
    RS_FAILED = 7
} rs_status;

/// Heap buffer owned by the caller. Release with rs_buffer_free.
typedef struct {
    uint8_t *bytes;
    size_t length;
} rs_buffer;

void rs_buffer_free(rs_buffer *buffer);

/// Message of the last failure on this thread. Valid until the next call on this thread.
const char *rs_last_error(void);

// MARK: Identity

typedef struct rs_identity rs_identity;

/// Opens a PKCS#12 container held in memory. `password` is UTF-8 and never stored.
rs_status rs_identity_open(const uint8_t *p12, size_t length, const char *password, rs_identity **out);
void rs_identity_close(rs_identity *identity);
rs_status rs_identity_copy_certificate(const rs_identity *identity, rs_buffer *der);
/// True when the certificate's issuing chain ends in an Apple root certificate.
bool rs_identity_is_apple_issued(const rs_identity *identity);

// MARK: Certificates

typedef struct {
    char *common_name;
    char *organization;
    char *organizational_unit;
    char *issuer_common_name;
    char *serial_number;
    int64_t not_before;
    int64_t not_after;
    bool allows_code_signing;
} rs_certificate_info;

rs_status rs_certificate_read(const uint8_t *der, size_t length, rs_certificate_info *out);
void rs_certificate_info_free(rs_certificate_info *info);

// MARK: Local server identity

/// Creates a certificate for `host` and the authority that issued it. The authority's private key is
/// destroyed before this returns, so it can never issue anything else.
/// `p12` receives the server's key and certificate, `authority_der` the certificate to trust.
rs_status rs_local_identity_create(const char *host, int days, const char *password,
                                   rs_buffer *p12, rs_buffer *authority_der);

// MARK: CMS

/// Verifies the signature of a CMS message. Pass `detached` for detached content, or NULL.
/// `content`, `signer_der` and `apple_trusted` may be NULL.
rs_status rs_cms_verify(const uint8_t *cms, size_t length,
                        const uint8_t *detached, size_t detached_length,
                        rs_buffer *content, rs_buffer *signer_der, bool *apple_trusted);

/// Copies the first OCTET STRING value of a signed attribute.
rs_status rs_cms_copy_signed_attribute(const uint8_t *cms, size_t length, const char *oid, rs_buffer *out);

// MARK: Signing

typedef struct {
    const char *path;
    const char *team_identifier;
    /// NULL for loose binaries: the identifier is then derived from the file.
    const char *bundle_identifier;
    const uint8_t *entitlements;
    size_t entitlements_length;
    const uint8_t *info_plist;
    size_t info_plist_length;
    const uint8_t *code_resources;
    size_t code_resources_length;
} rs_sign_request;

/// Signs every slice of a Mach-O file in place. The caller must have validated the file's structure.
rs_status rs_macho_sign(const rs_identity *identity, const rs_sign_request *request);

#ifdef __cplusplus
}
#endif
#endif
