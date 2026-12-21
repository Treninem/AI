// Requires the real ordinary probation transport primitives, not the review
// fixture, but uses a *different* separately authenticated launch session.
namespace {
class OrdinaryCommittedChildGrant;
class OrdinaryLiveCommittedMain final {
	friend class OrdinaryCommittedChildGrant; // The future verified native COMMITTED driver only.
	Pin pipe,root_process,exact_child_image,selector,original_lease;
	std::unique_ptr<OrdinaryCoreAssetPins> preserved_core;
	BY_HANDLE_FILE_INFORMATION exact_id{},selector_id{},lease_id{};
	std::wstring exact_path,verified_original_root,lease_path;
	trenvoq_probation::Challenge signed_launch_binding{};
	trenvoq_probation::Locator accepted_locator{};
	std::string manifest,image;
	uint64_t bytes=0,root_birth=0,child_birth=0,health_deadline=0;
	DWORD root_pid=0,child_pid=0;
	bool sent=false,session_failed=false;
	mutable trenvoq_ordinary_main_accept::ChildLifetime lifetime;
	OrdinaryLiveCommittedMain()=default;
	static std::unique_ptr<OrdinaryLiveCommittedMain> armed;
	// Grantee is a live exact process, not cached startup approval or a path.
	bool owner_binding_live() const {
		if(!root_pid||child_pid!=GetCurrentProcessId()||root_pid==child_pid||
			pipe.h==INVALID_HANDLE_VALUE||root_process.h==INVALID_HANDLE_VALUE||
			WaitForSingleObject(root_process.h,0)!=WAIT_TIMEOUT||GetProcessId(root_process.h)!=root_pid)return false;
		ULONG observed_pid=0;uint64_t root_now=0,child_now=0;
		std::wstring child_path;BY_HANDLE_FILE_INFORMATION file_now{},record_now{},lease_now{};
		BOOL in_job=FALSE;
		return PeekNamedPipe(pipe.h,nullptr,0,nullptr,nullptr,nullptr)&&
			GetNamedPipeServerProcessId(pipe.h,&observed_pid)&&observed_pid==root_pid&&
			probation_birth(root_process.h,root_now)&&root_now==root_birth&&
			probation_birth(GetCurrentProcess(),child_now)&&child_now==child_birth&&
			probation_path(GetCurrentProcess(),child_path)&&child_path==exact_path&&
			IsProcessInJob(GetCurrentProcess(),nullptr,&in_job)&&in_job&&
			selector.h!=INVALID_HANDLE_VALUE&&GetFileInformationByHandle(selector.h,&record_now)&&
			identify(original_lease,lease_path,false,lease_now)&&same_file(lease_id,lease_now)&&
			lease_now.nNumberOfLinks==1&&CompareFileTime(&lease_id.ftCreationTime,&lease_now.ftCreationTime)==0&&
			same_file(selector_id,record_now)&&length(selector_id)==length(record_now)&&
			CompareFileTime(&selector_id.ftLastWriteTime,&record_now.ftLastWriteTime)==0&&
			identify(exact_child_image,exact_path,false,file_now)&&same_file(file_now,exact_id)&&
			length(file_now)==bytes&&CompareFileTime(&file_now.ftLastWriteTime,&exact_id.ftLastWriteTime)==0;
	}
	// Until a normal supervisor acknowledges the exact Main receipt over
	// the owned channel, startup admission remains bounded even for phase 3.
	// A receipt write alone cannot extend application lifetime.
	bool live() const {
		if(session_failed)return false;
		const bool binding=owner_binding_live();
		return lifetime.live(GetTickCount64(),health_deadline,binding);
	}
	bool report_phase3(trenvoq_ordinary_main_health::Wire &health,uint64_t end) {
		using namespace trenvoq_ordinary_main_accept;
		const std::string_view leaf(reinterpret_cast<const char*>(signed_launch_binding.data()+44),27);
		Expected expected;
		ChildSequence sequence;
		Wire ack{};
		DWORD trailing=0;
		const auto current=[&](){return GetTickCount64()<end&&live();};
		if(!Expected::from_phase3(expected,signed_launch_binding,accepted_locator,
				root_pid,root_birth,child_pid,child_birth,leaf,manifest,image,bytes)||
				health!=expected.health_frame()||!current()||
				!probation_io(pipe.h,root_process.h,health.data(),health.size(),end,true)||
				!current()||!sequence.receipt_written()||
				!probation_io(pipe.h,root_process.h,ack.data(),ack.size(),end,false)||!current()||
				!PeekNamedPipe(pipe.h,nullptr,0,nullptr,&trailing,nullptr)||trailing||
				!sequence.accept_frame(expected,ack.data(),ack.size())||!current()) {
			sequence.disconnect();
			session_failed=true;
			return false;
		}
		const bool binding=owner_binding_live();
		return lifetime.acknowledge(sequence,GetTickCount64(),end,binding);
	}

public:
	static int state() {return armed&&armed->preserved_core&&armed->live()?3:0;}
	static String core_path(int64_t kind) {
		auto &s=armed;
		if((kind!=1&&kind!=2)||!s||!s->preserved_core||!s->live())return {};
		const auto path=s->preserved_core->resolve(int(kind));
		return s->live()?path:String();
	}
	static bool report() {
		auto &s=armed;
		if(!s||s->sent||!s->live())return false;
		auto *tree=SceneTree::get_singleton();
		auto *scene=tree?tree->get_current_scene():nullptr;
		if(!scene||scene->get_scene_file_path()!="res://main.tscn"||!scene->is_ready())return false;
		// Main/window existence is not enough when retained Core files have
		// failed their signed identity checks. Recheck both before issuing
		// the receipt. This does not claim that inference has run.
		if(!s->preserved_core||s->preserved_core->resolve(1).is_empty()||
				!s->live()||s->preserved_core->resolve(2).is_empty()||!s->live())return false;
		trenvoq_ordinary_main_health::Wire wire{};
		if(!trenvoq_ordinary_main_health::encode(wire,s->signed_launch_binding,s->manifest,s->image,s->bytes))return false;
		s->sent=true; // Never retry, even after a partial write/disconnect.
		const auto end=std::min<uint64_t>(s->health_deadline,GetTickCount64()+1500);
		if(s->signed_launch_binding[71]==3)return s->report_phase3(wire,end);
		return s->live()&&probation_io(s->pipe.h,s->root_process.h,wire.data(),wire.size(),end,true)&&s->live();
	}
};
std::unique_ptr<OrdinaryLiveCommittedMain> OrdinaryLiveCommittedMain::armed;
class OrdinaryCommittedChildGrant {
	static bool attempted;
public:
	static void arm_once() {
		if(attempted)return;
		attempted=true;
		OrdinaryCandidatePeer peer;
		if(!accept_ordinary_candidate(true,peer))return;
		auto s=std::unique_ptr<OrdinaryLiveCommittedMain>(new(std::nothrow) OrdinaryLiveCommittedMain);
		if(!s)return;
		const auto move_pin=[](Pin &to,Pin &from){to.h=from.h;from.h=INVALID_HANDLE_VALUE;};
		move_pin(s->pipe,peer.pipe);move_pin(s->root_process,peer.owner);
		move_pin(s->exact_child_image,peer.image);move_pin(s->selector,peer.selector);move_pin(s->original_lease,peer.original_lease);
		s->exact_id=peer.image_id;s->selector_id=peer.selector_id;s->exact_path=std::move(peer.path);
		s->verified_original_root=std::move(peer.original_root);s->signed_launch_binding=peer.binding;s->accepted_locator=peer.accepted_locator;
		s->manifest=std::move(peer.manifest);s->image=std::move(peer.image_sha);s->bytes=peer.bytes;
		s->root_birth=peer.owner_birth;s->child_birth=peer.child_birth;
		s->root_pid=peer.owner_pid;s->child_pid=peer.child_pid;
		s->health_deadline=GetTickCount64()+35000;
		s->lease_path=peer.workspace+LR"(\owner.lease)";
		if(!identify(s->original_lease,s->lease_path,false,s->lease_id)||
				s->lease_id.nNumberOfLinks!=1)return;
		if(!s->live())return;
		s->preserved_core=OrdinaryCoreAssetPins::open_from_signed_bridge(s->root_process.h,
				peer.signed_bridge,peer.bridge_signature);
		if(s->preserved_core&&s->live())OrdinaryLiveCommittedMain::armed=std::move(s);
	}
};
bool OrdinaryCommittedChildGrant::attempted=false;
}
int ordinary_committed_startup_state() {
	OrdinaryCommittedChildGrant::arm_once();
	return OrdinaryLiveCommittedMain::state();
}
bool ordinary_report_initialized_main() {return OrdinaryLiveCommittedMain::report();}

String ordinary_committed_core_asset_path(int64_t kind) {return OrdinaryLiveCommittedMain::core_path(kind);}
