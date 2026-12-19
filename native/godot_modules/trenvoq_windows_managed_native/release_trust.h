#ifndef TRENVOQ_WINDOWS_MANAGED_NATIVE_RELEASE_TRUST_H
#define TRENVOQ_WINDOWS_MANAGED_NATIVE_RELEASE_TRUST_H

#include "core/variant/variant.h"

namespace trenvoq_release_trust {
// Existing application release key, byte for byte SPKI. No runtime override.
inline constexpr char RELEASE_KEY_PEM[] = R"PEM(-----BEGIN PUBLIC KEY-----
MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAzSvge0quLizzl7Vy58VB
ZcpWX6VEjVXGTsHvBKTsiw/wNI9xTBEse10jxmXV+ZxLwp5fEqjVczK7aHbFnPKY
m9wnmuKBlczauGyj2/se+2DDRLLcZ0Zw+FWE7RcqJjL9+Cwx5v2ZMWdrQZsmJosQ
enIENL7DrGDurIS7vRAgDIxrkAKp3cFXZ4R3pA7EI/LQCUeRDeTE0HsWgLYHpnDs
3Adf/jL5fKi39MF+K9PMOufgn6H/7g/J222zwWSluAvqOpHAFWDHR6sDXh/utfXn
UmbDmfZkudEMuo7uXDIfPsOqcbP+q8xQLXcnoevs4cESEyruSI8kRsESXQk9HRNX
ZbrOPn3lz1Hh7hL5jWPPDAxA+sTyr3MzNXs7S+S+dD6NVetZBtL4v1l0i8Raqu54
kGfwC19R6iEaAP0sZb1AqppD12r9rkAh86xHeUbgnYS3VCiO+6dnk7d6vIhmgN78
Gt0gLri/9IYPX4/MyzDd9ueE/D5hnVVRT3e3Z01wrQ/sr2M5NTAxnlCD+Q5rzSj2
MNi/cB8Kzd7TrelWJKS3MFlKISk14UzNeX98BtbgIXkzBHKC57FIf92wp/85eQgM
PlrxmrF5Lzd0kDOU0iwOjcrX562HmfAdMGFRrEwrGq+ZIiQnBE1zOR8HpijdwIYI
DCUtHuApQ0sGRKRqbCQNo6sCAwEAAQ==
-----END PUBLIC KEY-----
)PEM";

// Authenticity of this exact byte string only. Not a manifest, lease, or install authorization.
bool verify_detached_signature(const PackedByteArray &p_raw, const PackedByteArray &p_signature);
} // namespace trenvoq_release_trust

#endif
