#pragma once
// Disposable Windows review only. The session owns two image-specific WFP
// blocks and dies with this process; never changes the general firewall,
// installs a service or uses an external rule/caller-supplied path.
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION)
#include <windows.h>
#include <fwpmu.h>
#include <sddl.h>
#include <array>
#include <cstdint>
#include <cwchar>
#include <cstring>
#include <string>
namespace trenvoq_fixture_offline {
// Official Windows SDK fwpmtypes.h and fwpmu.h ABI constants. MinGW can
// provide the API/structs without providing these flag macros or GUIDs.
inline constexpr UINT32 dynamic_session_flag=0x00000001;
inline constexpr UINT32 clear_action_right_flag=0x00000008;
#ifdef FWPM_SESSION_FLAG_DYNAMIC
static_assert(dynamic_session_flag == FWPM_SESSION_FLAG_DYNAMIC);
#endif
#ifdef FWPM_FILTER_FLAG_CLEAR_ACTION_RIGHT
static_assert(clear_action_right_flag == FWPM_FILTER_FLAG_CLEAR_ACTION_RIGHT);
#endif
inline constexpr GUID ale_app_id{0xd78e1e87,0x8644,0x4ea5,{0x94,0x37,0xd8,0x09,0xec,0xef,0xc9,0x71}};
inline constexpr GUID auth_connect_v4{0xc38d57d1,0x05a7,0x4c33,{0x90,0x4f,0x7f,0xbc,0xee,0xe6,0x0e,0x82}};
inline constexpr GUID auth_connect_v6{0x4a72393b,0x319f,0x44bc,{0x84,0xc3,0xba,0x54,0xdc,0xb3,0xb6,0xb4}};
inline constexpr std::array<GUID,2> outbound_layers{auth_connect_v4,auth_connect_v6};
class Scope {
	HMODULE api=nullptr;
	HANDLE engine=nullptr;
	FWP_BYTE_BLOB *app=nullptr;
	std::array<UINT64,2> ids{};
	decltype(&FwpmEngineClose0) close_engine=nullptr;
	decltype(&FwpmFreeMemory0) free_mem=nullptr;
	decltype(&FwpmFilterGetById0) filter_by_id=nullptr;
	template<class T> T get(const char *n) const {return reinterpret_cast<T>(GetProcAddress(api,n));}
public:
	Scope()=default;
	Scope(const Scope&)=delete;
	Scope&operator=(const Scope&)=delete;
	~Scope() {
		if(app&&free_mem){void *p=app;free_mem(&p);}
		if(engine&&close_engine)close_engine(engine);
		if(api)FreeLibrary(api);
	}
	// Only the app's independently pinned canonical candidate supplies image.
	bool protect_owned_fixture(const std::wstring &image,const std::array<std::uint8_t,16> &identifier) {
		if(api||image.rfind(L"\\\\?\\",0)!=0||image.size()<7||image[5]!=L':'||image[6]!=L'\\')return false;
		api=LoadLibraryExW(L"fwpuclnt.dll",nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32);
		if(!api)return false;
		close_engine=get<decltype(&FwpmEngineClose0)>("FwpmEngineClose0");
		free_mem=get<decltype(&FwpmFreeMemory0)>("FwpmFreeMemory0");
		filter_by_id=get<decltype(&FwpmFilterGetById0)>("FwpmFilterGetById0");
		const auto open=get<decltype(&FwpmEngineOpen0)>("FwpmEngineOpen0");
		const auto app_id=get<decltype(&FwpmGetAppIdFromFileName0)>("FwpmGetAppIdFromFileName0");
		const auto add_sublayer=get<decltype(&FwpmSubLayerAdd0)>("FwpmSubLayerAdd0");
		const auto add=get<decltype(&FwpmFilterAdd0)>("FwpmFilterAdd0");
		if(!close_engine||!open||!free_mem||!filter_by_id||!app_id||!add_sublayer||!add)return false;
		// No persisted object: without a live dynamic engine and both hard
		// block filters the separately owned candidate remains suspended.
		FWPM_SESSION0 session{};session.flags=dynamic_session_flag;session.txnWaitTimeoutInMSec=1200;
		if(open(nullptr,RPC_C_AUTHN_WINNT,nullptr,&session,&engine)!=ERROR_SUCCESS||
				app_id(image.c_str()+4,&app)!=ERROR_SUCCESS||!app||!app->size||!app->data)return false;
		FWPM_SUBLAYER0 sub{};
		bool fresh=false;for(auto b:identifier)fresh|=b!=0;
		static_assert(sizeof(GUID)==16);
		if(!fresh)return false;
		std::memcpy(&sub.subLayerKey,identifier.data(),identifier.size());
		// Fresh random key; no open/replace of an existing sublayer.
		sub.displayData.name=const_cast<wchar_t*>(L"TRENVOQ disposable owner-only image filter");
		sub.weight=0xffff;
		if(add_sublayer(engine,&sub,nullptr)!=ERROR_SUCCESS)return false;
		FWPM_FILTER_CONDITION0 app_condition{};
		app_condition.fieldKey=ale_app_id;
		app_condition.matchType=FWP_MATCH_EQUAL;
		app_condition.conditionValue.type=FWP_BYTE_BLOB_TYPE;
		app_condition.conditionValue.byteBlob=app;
		for(std::size_t i=0;i<outbound_layers.size();++i) {
			FWPM_FILTER0 filter{};
			filter.displayData.name=const_cast<wchar_t*>(L"TRENVOQ disposable candidate outbound hard block");
			filter.layerKey=outbound_layers[i];filter.subLayerKey=sub.subLayerKey;
			filter.weight.type=FWP_UINT8;filter.weight.uint8=15;
			filter.action.type=FWP_ACTION_BLOCK;filter.flags=clear_action_right_flag;
			filter.numFilterConditions=1;filter.filterCondition=&app_condition;
			if(add(engine,&filter,nullptr,&ids[i])!=ERROR_SUCCESS||!ids[i])return false;
		}
		return active();
	}
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_MINI_PROBE
	std::array<UINT64,2> snapshot_only_for_disposable_probe() const { return ids; }
#endif
	bool active() const {
		if(!engine||!app||!filter_by_id||!free_mem||!ids[0]||!ids[1]||ids[0]==ids[1])return false;
		for(std::size_t i=0;i<outbound_layers.size();++i) {
			FWPM_FILTER0 *found=nullptr;
			if(filter_by_id(engine,ids[i],&found)!=ERROR_SUCCESS||!found)return false;
			bool ok=found->filterId==ids[i]&&IsEqualGUID(found->layerKey,outbound_layers[i])&&
					found->action.type==FWP_ACTION_BLOCK&&(found->flags&clear_action_right_flag)&&
					found->numFilterConditions==1&&found->filterCondition;
			if(ok){
				const auto &f=found->filterCondition[0];
				const auto *blob=f.conditionValue.type==FWP_BYTE_BLOB_TYPE?f.conditionValue.byteBlob:nullptr;
				ok=IsEqualGUID(f.fieldKey,ale_app_id)&&f.matchType==FWP_MATCH_EQUAL&&blob&&
						blob->size==app->size&&blob->data&&std::memcmp(blob->data,app->data,blob->size)==0;
			}
			void *p=found;free_mem(&p);
			if(!ok)return false;
		}
		return true;
	}
};
}
#endif
