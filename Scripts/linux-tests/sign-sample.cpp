// sign-sample <file.p12> <password> <binary> <identifier> [entitlements]: signs with RaySign's own core.
#include "RaySignBridge.h"
#include <cstdio>
#include <fstream>
#include <iterator>
#include <string>

static std::string Read(const char *path)
{
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), {}};
}

int main(int argc, char **argv)
{
    if (argc < 5) return 2;
    std::string p12 = Read(argv[1]), entitlements = argc > 5 ? Read(argv[5]) : "";
    rs_identity *identity = nullptr;
    rs_status status = rs_identity_open(reinterpret_cast<const uint8_t *>(p12.data()), p12.size(), argv[2], &identity);
    if (status == RS_OK) {
        rs_sign_request request = {};
        request.path = argv[3];
        request.team_identifier = "ORIGINAL01";
        request.bundle_identifier = argv[4];
        request.entitlements = reinterpret_cast<const uint8_t *>(entitlements.data());
        request.entitlements_length = entitlements.size();
        status = rs_macho_sign(identity, &request);
        rs_identity_close(identity);
    }
    if (status != RS_OK) fprintf(stderr, "%s: %s\n", argv[3], rs_last_error());
    return status;
}
