#include "register_types.h"
#include "managed_inventory.h"
#include "release_trust.h"
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF)
#include "owned_bootstrap.h"
#endif
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
#include "owned_bootstrap.h"
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/os/memory.h"
#include "core/variant/dictionary.h"

class TrenvoqWindowsManagedNative : public Object {
	GDCLASS(TrenvoqWindowsManagedNative, Object);

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("managed_update_ready"), &TrenvoqWindowsManagedNative::managed_update_ready);
		ClassDB::bind_method(D_METHOD("scan_managed_install"), &TrenvoqWindowsManagedNative::scan_managed_install);
		ClassDB::bind_method(D_METHOD("verify_release_signature", "raw", "signature"), &TrenvoqWindowsManagedNative::verify_release_signature);
	}

public:
	bool managed_update_ready() const { return false; }
	Dictionary scan_managed_install() const { return trenvoq_managed_inventory::scan_own_install(); }
	bool verify_release_signature(const PackedByteArray &p_raw, const PackedByteArray &p_signature) const {
		return trenvoq_release_trust::verify_detached_signature(p_raw, p_signature);
	}
};

static TrenvoqWindowsManagedNative *managed_native = nullptr;

#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF)
// Separately built disposable controller only. Accept signed bytes, never
// paths, OS identifiers, handles, key material, slots, or readiness flags.
class TrenvoqFixtureRetainedCacheNative : public Object {
	GDCLASS(TrenvoqFixtureRetainedCacheNative,Object);
protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("prove_original_lease","bridge","bridge_sig","bundle","bundle_sig","target","target_sig"),
				&TrenvoqFixtureRetainedCacheNative::prove_original_lease);
	}
public:
	bool prove_original_lease(const PackedByteArray &bridge,const PackedByteArray &bridge_sig,
			const PackedByteArray &bundle,const PackedByteArray &bundle_sig,
			const PackedByteArray &target,const PackedByteArray &target_sig) {
		auto owner=trenvoq_owned_bootstrap::SignedOwnerInventoryPins::verify_retained_cache(
				bridge,bridge_sig,bundle,bundle_sig,target,target_sig);
		if(!owner)return false;
		auto scoped=owner->exercise_retained_cache_bootstrap_for_fixture(10000);
		if(!scoped)return false;
		// Kill/shutdown the exact owned helper while the original lease,
		// scratch and file pins are still held. No installed state changes.
		scoped.reset();
		return true;
	}
};
static TrenvoqFixtureRetainedCacheNative *fixture_retained_cache_native=nullptr;
#endif


#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
class TrenvoqFixtureOwnedMainNative : public Object {
	GDCLASS(TrenvoqFixtureOwnedMainNative,Object);
protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("verify_and_consume_owned_main_ticket"),&TrenvoqFixtureOwnedMainNative::verify);
		ClassDB::bind_method(D_METHOD("owned_main_grant_is_live"),&TrenvoqFixtureOwnedMainNative::live);
		ClassDB::bind_method(D_METHOD("report_observed_owned_main_ready"),&TrenvoqFixtureOwnedMainNative::report);
		ClassDB::bind_method(D_METHOD("cancel_owned_main_fixture"),&TrenvoqFixtureOwnedMainNative::cancel);
	}
public:
	bool verify() { return trenvoq_owned_bootstrap::fixture_candidate_verify_main_ticket_once(); }
	bool live() const { return trenvoq_owned_bootstrap::fixture_candidate_main_grant_live(); }
	bool report() { return trenvoq_owned_bootstrap::fixture_candidate_report_main_ready(); }
	void cancel() { trenvoq_owned_bootstrap::fixture_candidate_cancel_main(); }
};
static TrenvoqFixtureOwnedMainNative *fixture_main_native=nullptr;
#endif

void initialize_trenvoq_windows_managed_native_module(ModuleInitializationLevel p_level) {
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
	if(p_level==MODULE_INITIALIZATION_LEVEL_CORE||p_level==MODULE_INITIALIZATION_LEVEL_SCENE) {
		wchar_t enabled[2]{};
		if(GetEnvironmentVariableW(L"TRENVOQ_OWNED_REVIEW_CHILD_TRACE",enabled,2)==1&&enabled[0]==L'1') {
			const auto pipe=GetStdHandle(STD_ERROR_HANDLE);
			char marker[]="TRENVOQ_MAIN_CHILD_TRACE_0\n";
			marker[sizeof(marker)-3]=p_level==MODULE_INITIALIZATION_LEVEL_CORE?'8':'9';
			DWORD wrote=0;
			if(pipe&&pipe!=INVALID_HANDLE_VALUE&&GetFileType(pipe)==FILE_TYPE_PIPE)
				WriteFile(pipe,marker,sizeof(marker)-1,&wrote,nullptr);
		}
	}
#endif
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	Engine *engine = Engine::get_singleton();
	if (!engine || managed_native || engine->has_singleton("TrenvoqWindowsManagedNative") ||
			ClassDB::class_exists("TrenvoqWindowsManagedNative")) {
		return;
	}

	// Script may call the singleton but cannot construct this native class.
	GDREGISTER_ABSTRACT_CLASS(TrenvoqWindowsManagedNative);
	managed_native = memnew(TrenvoqWindowsManagedNative);
	engine->add_singleton(Engine::Singleton("TrenvoqWindowsManagedNative", managed_native, "TrenvoqWindowsManagedNative"));
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF)
	if(!engine->has_singleton("TrenvoqFixtureRetainedCacheNative")&&!ClassDB::class_exists("TrenvoqFixtureRetainedCacheNative")) {
		GDREGISTER_ABSTRACT_CLASS(TrenvoqFixtureRetainedCacheNative);
		fixture_retained_cache_native=memnew(TrenvoqFixtureRetainedCacheNative);
		engine->add_singleton(Engine::Singleton("TrenvoqFixtureRetainedCacheNative",fixture_retained_cache_native,
				"TrenvoqFixtureRetainedCacheNative"));
	}
#endif
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
	if(!engine->has_singleton("TrenvoqFixtureOwnedMainNative")&&!ClassDB::class_exists("TrenvoqFixtureOwnedMainNative")){
		GDREGISTER_ABSTRACT_CLASS(TrenvoqFixtureOwnedMainNative);
		fixture_main_native=memnew(TrenvoqFixtureOwnedMainNative);
		engine->add_singleton(Engine::Singleton("TrenvoqFixtureOwnedMainNative",fixture_main_native,"TrenvoqFixtureOwnedMainNative"));
	}
#endif
}

void uninitialize_trenvoq_windows_managed_native_module(ModuleInitializationLevel p_level) {
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF)
	if(p_level==MODULE_INITIALIZATION_LEVEL_SCENE&&fixture_retained_cache_native) {
		Engine *engine=Engine::get_singleton();
		if(engine&&engine->get_singleton_object("TrenvoqFixtureRetainedCacheNative")==fixture_retained_cache_native)
			engine->remove_singleton("TrenvoqFixtureRetainedCacheNative");
		memdelete(fixture_retained_cache_native);
		fixture_retained_cache_native=nullptr;
	}
#endif
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
	if(p_level==MODULE_INITIALIZATION_LEVEL_SCENE&&fixture_main_native){
		Engine *engine=Engine::get_singleton();
		if(engine&&engine->get_singleton_object("TrenvoqFixtureOwnedMainNative")==fixture_main_native)
			engine->remove_singleton("TrenvoqFixtureOwnedMainNative");
		trenvoq_owned_bootstrap::fixture_candidate_cancel_main();
		memdelete(fixture_main_native);
		fixture_main_native=nullptr;
	}
#endif
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE && managed_native) {
		Engine *engine = Engine::get_singleton();
		if (engine && engine->has_singleton("TrenvoqWindowsManagedNative") &&
				engine->get_singleton_object("TrenvoqWindowsManagedNative") == managed_native) {
			engine->remove_singleton("TrenvoqWindowsManagedNative");
		}
		memdelete(managed_native);
		managed_native = nullptr;
	}
}
