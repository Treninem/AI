#include "owner_preparation_name.h"
#include <cassert>
#include <iostream>
using namespace trenvoq_owned_bootstrap;
int main() {
	const auto path=R"(\\?\Volume{12345678-9abc-4def-8012-3456789abcde}\Users\fixture\AppData\Local\Programs\AuroraFox)";
	const std::string sha(64,'a');
	const std::array<uint32_t,3> id={1u,0xdeadbeefu,0xffffffffu};
	const std::string expected=std::string("trenvoq-private-sibling-v2\n")+path+"\n00000001:deadbeefffffffff\n"+sha+"\n";
	assert(preparation_namespace_message(path,id,sha)==expected);
	assert(preparation_namespace_message(path,id,sha).find("00000001:deadbeef:ffffffff")==std::string::npos);
	assert(preparation_namespace_message("x\ny",id,sha).empty());
	assert(preparation_namespace_message(path,{0,1,1},sha).empty());
	assert(preparation_namespace_message(path,{1,0,0},sha).empty());
	assert(preparation_namespace_message(path,id,std::string(64,'A')).empty());
	std::cout << "TRENVOQ_EXISTING_DISPATCHER_LEASE_NAMESPACE_CONTRACT_OK\n";
}
