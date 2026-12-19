#include "detached_dispatcher_descriptor.h"
#include <cassert>
#include <iostream>
#include <string>

using namespace trenvoq_owned_bootstrap;

int main() {
	const std::string hash(64, 'a');
	const std::string original =
			"{\"schema\":\"trenvoq.windows.dispatcher.bundle.v2\",\"channel\":\"stable\","
			"\"bridge_version\":\"1.5.0.5\",\"bridge_sha256\":\"" + hash +
			"\",\"target_version\":\"1.5.0.9\",\"target_manifest_sha256\":\"" + hash +
			"\",\"helper\":{\"path\":\"TrenvoqManagedDispatcher.exe\",\"sha256\":\"" + hash + "\",\"size\":240}}";
	DetachedDispatcherDescriptor parsed;
	assert(DescriptorReader(original).read(parsed));
	assert(parsed.bridge_sha256 == hash && parsed.manifest_sha256 == hash && parsed.helper_sha256 == hash);
	assert(parsed.target_version == "1.5.0.9" && parsed.helper_size == 240);
	const auto alter = [&](std::string key, std::string value) {
		std::string changed = original;
		const auto at = changed.find(key);
		assert(at != std::string::npos);
		changed.replace(at, key.size(), value);
		assert(!DescriptorReader(changed).read(parsed));
	};
	alter("\"bridge_version\"", "\"channel\"");
	alter("\"target_version\"", "\"digest\"");
	alter("1.5.0.9", "1.5.0.5");
	alter("1.5.0.9", "1.5.0.09");
	alter("1.5.0.9", "1.5.0.65536");
	alter(hash, std::string(64, 'A'));
	alter("TrenvoqManagedDispatcher.exe", "../TrenvoqManagedDispatcher.exe");
	alter("TrenvoqManagedDispatcher.exe", "TrenvoqManagedDispatcher\\u002eexe");
	alter("\"size\":240", "\"size\":0");
	alter("\"size\":240", "\"size\":33554433");
	alter("\"size\":240", "\"size\":240.0");
	alter("\"size\":240", "\"size\":0240");
	alter("\"size\":240", "\"size\":240,\"size\":1");
	assert(!DescriptorReader(original+"{}").read(parsed));
	assert(!DescriptorReader(original.substr(0, original.size()-1)).read(parsed));
	assert(!DescriptorReader(std::string(16385,' ')).read(parsed));
	std::cout << "TRENVOQ_DETACHED_DESCRIPTOR_POLICY_OK signed_crypto_not_mocked_or_tested_here=true native_pins_not_exercised=true\n";
}
