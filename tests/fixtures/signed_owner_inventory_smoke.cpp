#include "signed_owner_inventory.h"
#include <cassert>
#include <iostream>

using namespace trenvoq_owned_bootstrap;
using owner_inventory::matches;
static void replace(std::string &text,std::string_view old,std::string_view next){
	const auto p=text.find(old); assert(p!=std::string::npos); text.replace(p,old.size(),next);
}
int main(){
	const std::string app_old(64,'a'), app_new(64,'b'), api(64,'c'), pc(64,'d'), hash(64,'e'), helper(64,'f'), commit(40,'1');
	const std::string bridge=R"({"channel":"stable","version":"1.5.0.5","windows_components":{"descriptor":{"schema":"trenvoq.windows.components.v1","base_version":"1.5.0.4","target_version":"1.5.0.5","files":[{"path":"AuroraFox.exe","size":100,"sha256":")"+app_old+R"("}]}}})";
	const auto item=[](std::string_view leaf,const std::string &sha){
		return std::string(R"({"path":")")+std::string(leaf)+R"(","size":123,"sha256":")"+sha+R"("})";
	};
	const std::string target=R"({"schema_version":2,"version":"1.5.0.6","channel":"stable","windows_managed":{"schema":"trenvoq.windows.managed.v2","layout":"trenvoq.windows.managed-core.v1","target_version":"1.5.0.6","target_commit":")"+commit+
			R"(","min_compatible_version":"1.5.0.5","managed_files":[)"+item("AuroraFox.exe",app_new)+","+item("api/install_api.ps1",api)+","+item("computer/install_computer.ps1",pc)+R"(],"blobs":{")"+app_new+
			R"(":{},")"+api+R"(":{},")"+pc+R"(":{}}}})";
	const std::string descriptor=R"({"schema":"trenvoq.windows.dispatcher.bundle.v2","channel":"stable","bridge_version":"1.5.0.5","bridge_sha256":")"+app_old+
			R"(","target_version":"1.5.0.6","target_manifest_sha256":")"+hash+R"(","helper":{"path":"TrenvoqManagedDispatcher.exe","size":123,"sha256":")"+helper+R"("}})";
	DetachedDispatcherDescriptor bound;
	assert(DescriptorReader(descriptor).read(bound));
	assert(matches(bridge,target,bound,hash,app_old,100));
	assert(!matches(bridge,target,bound,helper,app_old,100));
	assert(!matches(bridge,target,bound,hash,app_new,100));
	assert(!matches(bridge,target,bound,hash,app_old,101));
	for(auto mutation:{std::pair{"1.5.0.6","1.5.0.05"}, {"managed-core.v1","managed-core.v2"},
			{"computer/install_computer.ps1","profile/history.json"}, {"computer/install_computer.ps1","api/install_api.ps1"},
			{"\"channel\":\"stable\"","\"channel\":\"stable\",\"Channel\":\"stable\""},
			{"\"channel\":\"stable\"","\"channel\":\"stable\",\"channel\":\"stable\""},
			{"\"channel\"","\"cha\\u006enel\""}, {"\"channel\"","\"cha\nnel\""},
			{"123","1e2"}, {"123","0"}, {"123","268435457"}, {"stable","preview"}}) {
		auto wrong=target;replace(wrong,mutation.first,mutation.second);
		assert(!matches(bridge,wrong,bound,hash,app_old,100));
	}
	auto wrong=bridge; replace(wrong,"1.5.0.4","1.5.0.3");
	assert(!matches(wrong,target,bound,hash,app_old,100));
	wrong=bridge; replace(wrong,"\"AuroraFox.exe\"","\"model.gguf\"");
	assert(!matches(wrong,target,bound,hash,app_old,100));
	wrong=target; replace(wrong,app_new,app_old);
	assert(!matches(bridge,wrong,bound,hash,app_old,100));
	assert(!matches(bridge,target+std::string(1,'\0'),bound,hash,app_old,100));
	std::cout<<"TRENVOQ_WINDOWS_OWNER_INVENTORY_POLICY_OK grammar_only=true production_key_not_used=true\n";
}
