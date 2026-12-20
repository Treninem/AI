// Only for the disposable integrated job, before any Godot build.
#define WINDOWS_ENABLED
#define TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
#define TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
#define TRENVOQ_NATIVE_REVIEW_WFP_MINI_PROBE
#include "../../../native/godot_modules/trenvoq_windows_managed_native/review_owned_candidate_offline_wfp.h"
#include <objbase.h>
#include <cstdint>
#include <iostream>

int wmain(int argc,wchar_t **argv) {
	if(argc!=2) return 2;
	const std::wstring path=argv[1];
	if(path.rfind(L"\\\\?\\",0)!=0 ||
			path.find(L"\\tq-owned-wfp-preflight\\review-executable.exe")==std::wstring::npos) return 3;
	// Deterministic isolated per-run array populated from fresh OS UUID.
	GUID id{};
	if(CoCreateGuid(&id)!=S_OK) return 4;
	std::array<std::uint8_t,16> key{};
	std::memcpy(key.data(),&id,key.size());
	std::array<UINT64,2> installed{};
	{
		trenvoq_fixture_offline::Scope scoped;
		if(!scoped.protect_owned_fixture(path,key)||!scoped.active())return 5;
		installed=scoped.snapshot_only_for_disposable_probe();
	}
	// Independent readback from a new engine proves no lingering filter.
	const auto api=LoadLibraryExW(L"fwpuclnt.dll",nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32);
	if(!api)return 6;
	auto open=reinterpret_cast<decltype(&FwpmEngineOpen0)>(GetProcAddress(api,"FwpmEngineOpen0"));
	auto close=reinterpret_cast<decltype(&FwpmEngineClose0)>(GetProcAddress(api,"FwpmEngineClose0"));
	auto get=reinterpret_cast<decltype(&FwpmFilterGetById0)>(GetProcAddress(api,"FwpmFilterGetById0"));
	auto free_mem=reinterpret_cast<decltype(&FwpmFreeMemory0)>(GetProcAddress(api,"FwpmFreeMemory0"));
	if(!open||!close||!get||!free_mem)return 7;
	HANDLE engine=nullptr;
	if(open(nullptr,RPC_C_AUTHN_WINNT,nullptr,nullptr,&engine)!=ERROR_SUCCESS)return 8;
	bool gone=true;
	for(auto identity:installed) {
		FWPM_FILTER0 *found=nullptr;
		const auto result=get(engine,identity,&found);
		if(identity==0||result!=FWP_E_FILTER_NOT_FOUND||found)gone=false;
		if(found){void *p=found;free_mem(&p);}
	}
	close(engine);FreeLibrary(api);
	if(!gone)return 9;
	std::cout<<"TRENVOQ_WFP_DYNAMIC_PREFLIGHT_OK exact_image_both_layers=true released=true no_packet_test=true\n";
	return 0;
}
