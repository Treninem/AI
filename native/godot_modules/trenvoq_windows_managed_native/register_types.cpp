#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_EXPERIMENTAL_CORE_WORKER)
// Winsock2 must precede any Windows headers. This experiment is not enabled
// in existing stable builds and exports no generation or arbitrary launch.
#include "owned_core_worker_experimental_gate.h"
#endif
#include "register_types.h"
#include "managed_inventory.h"
#include "release_trust.h"
#include "owned_bootstrap.h"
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
#include "core/os/os.h"
#include "core/os/thread.h"
#include "core/object/callable_mp.h"
#include "scene/main/scene_tree.h"
#include "core/variant/dictionary.h"

class TrenvoqWindowsManagedNative : public Object {
	GDCLASS(TrenvoqWindowsManagedNative, Object);

	std::unique_ptr<trenvoq_owned_bootstrap::SignedOwnerInventoryPins> cache_owner;
	bool confirming_cache=false; // Main thread only, including nested modal messages.
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_EXPERIMENTAL_CORE_WORKER)
	std::unique_ptr<trenvoq_core_worker::ExperimentalCoreWorkerGate> experimental_core;
	static bool experimental_core_mode() {
		wchar_t enabled[2]{};
		return GetEnvironmentVariableW(L"TRENVOQ_NATIVE_CORE_WORKER_EXPERIMENT",enabled,2)==1&&enabled[0]==L'1';
	}
	const bool experimental_core_boot_locked=experimental_core_mode();
	static std::wstring exact_wide(const String &value) {
		const auto units=value.utf16();std::wstring out;
		for(int i=0;i<units.length();++i)out+=wchar_t(units[i]);
		return out;
	}
#endif

	void reap_closed_cache_session() {
		if(!confirming_cache&&cache_owner&&!cache_owner->ordinary_session_live())cache_owner.reset();
	}

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("run_owned_candidate_probation"), &TrenvoqWindowsManagedNative::run_owned_candidate_probation);
		ClassDB::bind_method(D_METHOD("owned_generation_startup_state"), &TrenvoqWindowsManagedNative::owned_generation_startup_state);
		ClassDB::bind_method(D_METHOD("report_owned_generation_main_health"), &TrenvoqWindowsManagedNative::report_owned_generation_main_health);
		ClassDB::bind_method(D_METHOD("owned_generation_core_asset_path","kind"), &TrenvoqWindowsManagedNative::owned_generation_core_asset_path);
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_EXPERIMENTAL_CORE_WORKER)
		ClassDB::bind_method(D_METHOD("experimental_owned_core_mode_locked"),&TrenvoqWindowsManagedNative::experimental_owned_core_mode_locked);
		ClassDB::bind_method(D_METHOD("experimental_owned_core_supported"),&TrenvoqWindowsManagedNative::experimental_owned_core_supported);
		ClassDB::bind_method(D_METHOD("experimental_owned_core_start","profile_id"),&TrenvoqWindowsManagedNative::experimental_owned_core_start);
		ClassDB::bind_method(D_METHOD("experimental_owned_core_status"),&TrenvoqWindowsManagedNative::experimental_owned_core_status);
		ClassDB::bind_method(D_METHOD("experimental_owned_core_retire"),&TrenvoqWindowsManagedNative::experimental_owned_core_retire);
#endif
		ClassDB::bind_method(D_METHOD("managed_update_ready"), &TrenvoqWindowsManagedNative::managed_update_ready);
		ClassDB::bind_method(D_METHOD("probe_ordinary_root_no_selector"), &TrenvoqWindowsManagedNative::probe_ordinary_root_no_selector);
		ClassDB::bind_method(D_METHOD("scan_managed_install"), &TrenvoqWindowsManagedNative::scan_managed_install);
		ClassDB::bind_method(D_METHOD("verify_release_signature", "raw", "signature"), &TrenvoqWindowsManagedNative::verify_release_signature);
		ClassDB::bind_method(D_METHOD("preview_signed_ordinary_offer", "bridge", "bridge_signature",
				"target", "target_signature", "role", "role_signature", "checked_latest"),
				&TrenvoqWindowsManagedNative::preview_signed_ordinary_offer);
		ClassDB::bind_method(D_METHOD("confirm_ordinary_offer_custody", "bridge", "bridge_signature",
				"target", "target_signature", "role", "role_signature", "checked_latest"),
				&TrenvoqWindowsManagedNative::confirm_ordinary_offer_custody);
		ClassDB::bind_method(D_METHOD("begin_managed_cache","raw","signature","manifest_sha256","latest"),&TrenvoqWindowsManagedNative::begin_managed_cache);
		ClassDB::bind_method(D_METHOD("managed_part_offset","hash","index"),&TrenvoqWindowsManagedNative::managed_part_offset);
		ClassDB::bind_method(D_METHOD("append_managed_part","hash","index","offset","bytes"),&TrenvoqWindowsManagedNative::append_managed_part);
		ClassDB::bind_method(D_METHOD("finish_managed_part","hash","index"),&TrenvoqWindowsManagedNative::finish_managed_part);
		ClassDB::bind_method(D_METHOD("close_managed_cache","complete"),&TrenvoqWindowsManagedNative::close_managed_cache);

	}

public:
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_EXPERIMENTAL_CORE_WORKER)
	bool experimental_owned_core_mode_locked() const { return Thread::is_main_thread()&&experimental_core_boot_locked; }
	bool experimental_owned_core_supported() const {
		return Thread::is_main_thread()&&experimental_core_boot_locked&&experimental_core_mode()&&trenvoq_owned_bootstrap::ordinary_committed_startup_state()==3;
	}
	bool experimental_owned_core_start(const String &profile_id) {
		if(!experimental_owned_core_supported()||profile_id!="bundled_default")return false;
		if(experimental_core&&experimental_core->active())return false;
		// These paths are not supplied by GDScript: existing committed
		// signed asset provider validates and keeps its exact file pins.
		const String engine=trenvoq_owned_bootstrap::ordinary_committed_core_asset_path(2);
		const String model=trenvoq_owned_bootstrap::ordinary_committed_core_asset_path(1);
		if(engine.is_empty()||model.is_empty()||!experimental_owned_core_supported())return false;
		if(!experimental_core)experimental_core=std::make_unique<trenvoq_core_worker::ExperimentalCoreWorkerGate>();
		return experimental_core->start_signed_default(exact_wide(engine),exact_wide(model));
	}
	Dictionary experimental_owned_core_status() {
		Dictionary result;result["generation_enabled"]=false;
		if(!Thread::is_main_thread()){result["state"]="unsupported";result["active"]=false;return result;}
		using State=trenvoq_core_worker::ExperimentalCoreWorkerGate::State;
		const bool supported=experimental_owned_core_supported();
		const State state=experimental_core?(supported?experimental_core->poll():experimental_core->retire()):State::inactive;
		result["supported"]=supported;
		result["active"]=experimental_core&&experimental_core->active();
		result["listener_owned"]=state==State::listener_owned_no_generation;
		result["state"]=state==State::starting?"starting":state==State::listener_owned_no_generation?"listener_owned_no_generation":state==State::retiring?"retiring":state==State::identity_failed?"identity_failed":"inactive";
		return result;
	}
	bool experimental_owned_core_retire() {
		if(!Thread::is_main_thread())return false;
		if(!experimental_core)return true;
		return experimental_core->retire()==trenvoq_core_worker::ExperimentalCoreWorkerGate::State::inactive;
	}
#endif
	bool managed_update_ready() const { return false; }
	bool probe_ordinary_root_no_selector() const {
#ifdef WINDOWS_ENABLED
		if (!Thread::is_main_thread()) return false;
		using namespace trenvoq_owned_bootstrap;
		auto facts=OrdinaryRootRecovery::probe_exact_prior_absence_under_custody();
		return facts && facts->route()==RootRecoveryDecision::verified_no_selector;
#else
		return false;
#endif
	}
	int owned_generation_startup_state() const {
#ifdef WINDOWS_ENABLED
		return trenvoq_owned_bootstrap::ordinary_committed_startup_state();
#else
		return 0;
#endif
	}
	bool report_owned_generation_main_health() const {
#ifdef WINDOWS_ENABLED
		return trenvoq_owned_bootstrap::ordinary_report_initialized_main();
#else
		return false;
#endif
	}

	String owned_generation_core_asset_path(int64_t kind) const {
#ifdef WINDOWS_ENABLED
		if(!Thread::is_main_thread())return {};
		return trenvoq_owned_bootstrap::ordinary_committed_core_asset_path(kind);
#else
		return {};
#endif
	}

	bool run_owned_candidate_probation() const {
#ifdef WINDOWS_ENABLED
		return trenvoq_owned_bootstrap::ordinary_candidate_probation_receipt_once();
#else
		return false;
#endif
	}

	bool preview_signed_ordinary_offer(const PackedByteArray &bridge,const PackedByteArray &bridge_signature,
			const PackedByteArray &target,const PackedByteArray &target_signature,const PackedByteArray &role,
			const PackedByteArray &role_signature,const String &checked_latest) const {
		return trenvoq_owned_bootstrap::SignedOwnerInventoryPins::preview_signed_ordinary_offer(
				bridge,bridge_signature,target,target_signature,role,role_signature,checked_latest);
	}
	bool confirm_ordinary_offer_custody(const PackedByteArray &bridge,const PackedByteArray &bridge_signature,
			const PackedByteArray &target,const PackedByteArray &target_signature,const PackedByteArray &role,
			const PackedByteArray &role_signature,const String &checked_latest) {
		if(!Thread::is_main_thread()||confirming_cache||(cache_owner&&cache_owner->ordinary_session_live()))return false;
		auto *tree=Object::cast_to<SceneTree>(OS::get_singleton()->get_main_loop());
		if(!tree)return false;
		const auto reap=callable_mp(this,&TrenvoqWindowsManagedNative::reap_closed_cache_session);
		// Abort unopened, dead, and timed-out sessions on the existing app
		// loop even if the script forgets to call Close after cancellation.
		if(!tree->is_connected("process_frame",reap)&&tree->connect("process_frame",reap)!=OK)return false;
		cache_owner.reset();
		confirming_cache=true;
		cache_owner=trenvoq_owned_bootstrap::SignedOwnerInventoryPins::confirm_ordinary_offer_custody(
				bridge,bridge_signature,target,target_signature,role,role_signature,checked_latest);
		confirming_cache=false;
		return bool(cache_owner);
	}
	bool begin_managed_cache(const PackedByteArray &raw,const PackedByteArray &sig,const String &manifest,const String &latest) {
		return Thread::is_main_thread()&&!confirming_cache&&cache_owner&&cache_owner->begin_managed_cache(raw,sig,manifest,latest);
	}
	int64_t managed_part_offset(const String &sha,int64_t index) {
		return Thread::is_main_thread()&&!confirming_cache&&cache_owner?cache_owner->managed_part_offset(sha,index):-1;
	}
	bool append_managed_part(const String &sha,int64_t index,int64_t offset,const PackedByteArray &bytes) {
		return Thread::is_main_thread()&&!confirming_cache&&cache_owner&&cache_owner->append_managed_part(sha,index,offset,bytes);
	}
	bool finish_managed_part(const String &sha,int64_t index) {
		return Thread::is_main_thread()&&!confirming_cache&&cache_owner&&cache_owner->finish_managed_part(sha,index);
	}
	bool close_managed_cache(bool complete) {
		if(!Thread::is_main_thread()||confirming_cache||!cache_owner)return false;
		const bool cached=cache_owner->close_managed_cache(complete);
		cache_owner.reset();
		return cached;
	}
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
