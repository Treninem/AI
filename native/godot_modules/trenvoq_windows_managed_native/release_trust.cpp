#include "release_trust.h"

#include "core/crypto/crypto.h"
#include "core/crypto/hashing_context.h"

namespace trenvoq_release_trust {

bool verify_detached_signature(const PackedByteArray &p_raw, const PackedByteArray &p_signature) {
	// Match the native C# admission bounds and preserve the signed bytes verbatim.
	if (p_raw.size() < 2 || p_raw.size() > 8 * 1024 * 1024 || p_signature.size() != 512) {
		return false;
	}
	Ref<Crypto> crypto = Crypto::create();
	Ref<CryptoKey> key = CryptoKey::create();
	if (crypto.is_null() || key.is_null() || key->load_from_string(RELEASE_KEY_PEM, true) != OK) {
		return false;
	}

	Ref<HashingContext> hash;
	hash.instantiate();
	if (hash->start(HashingContext::HASH_SHA256) != OK || hash->update(p_raw) != OK) {
		return false;
	}
	const PackedByteArray digest = hash->finish();
	if (digest.size() != 32) {
		return false;
	}

	// Godot 4.7.1 mbedTLS verifies against the embedded RSA SPKI (PKCS#1 v1.5).
	return crypto->verify(HashingContext::HASH_SHA256, digest, p_signature, key);
}

} // namespace trenvoq_release_trust
