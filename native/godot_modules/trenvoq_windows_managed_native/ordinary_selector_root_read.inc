// Read-only first-transition selector; compiled in the normal Windows module.
// A retained selection is not authorization to spawn or hydrate a profile.
struct OrdinaryRootRecovery::Impl {
	Pin root,peer,workspace,lease,active,metadata,directory,generations,slot,api,computer;
	Pin verified_old_image;
	std::unique_ptr<KnownInstalledRootIdentity> pinned_origin;
	std::wstring old_image_path,workspace_path;
	std::wstring generation_path;
	std::string committed_image_sha;
	BY_HANDLE_FILE_INFORMATION committed_active_id{};
	std::array<PackedByteArray,6> exact_signed_documents;
	BY_HANDLE_FILE_INFORMATION old_image_id{},workspace_id{},lease_id{},trial_id{};
	trenvoq_ordinary_selector::Record recovered_trial{};
	bool first_trial_only=false;
	bool owns_restart_snapshot=false;
	std::array<Pin,6> catalogs;
	std::array<Pin,3> files;
	std::array<BY_HANDLE_FILE_INFORMATION,3> exact_files{};
	std::unique_ptr<SignedOwnerInventoryPins> authority;
	std::string previous_manifest,next_manifest,next_slot; // retained lineage input; no chain accepted yet.
};
OrdinaryRootRecovery::~OrdinaryRootRecovery()=default;
OrdinaryRootRecovery::OrdinaryRootRecovery(std::unique_ptr<Impl> h,RootRecoveryDecision d):held(std::move(h)),decision(d){}
std::unique_ptr<OrdinaryRootRecovery> OrdinaryRootRecovery::read_first_committed_root() {
	return read_bound(nullptr);
}
std::unique_ptr<OrdinaryRootRecovery> OrdinaryRootRecovery::read_first_under_original_lease(
		const ExistingDispatcherOwnerLease &source) {
	return read_bound(&source);
}
std::unique_ptr<OrdinaryRootRecovery> OrdinaryRootRecovery::probe_exact_prior_absence_under_custody() {
	// No script-supplied path, PID, or supplied lease. Existing handles only.
	return read_bound(nullptr,ReadIntent::prior_presence_only);
}
std::unique_ptr<OrdinaryRootRecovery> OrdinaryRootRecovery::read_bound(const ExistingDispatcherOwnerLease *source,ReadIntent intent) {
	const bool presence_only=intent==ReadIntent::prior_presence_only;
	const bool probing=presence_only||intent==ReadIntent::prior_startup_only;
	const bool recovering=intent!=ReadIntent::full_selection;
	using namespace trenvoq_ordinary_selector;
	const auto current=own_version().ascii();
	const auto version_scope=trenvoq_ordinary_prior::version_scope(
		std::string_view(current.get_data(),current.length()),presence_only,source!=nullptr);
	if(version_scope==trenvoq_ordinary_prior::VersionScope::denied)return {};
	// Same KnownFolder source as ordinary native parent, not environment.
	PWSTR local_name=nullptr;
	const HRESULT folder=SHGetKnownFolderPath(trenvoq_ordinary_known_folder::local_app_data<GUID>(),KF_FLAG_DONT_VERIFY,nullptr,&local_name);
	const auto folder_guard=std::unique_ptr<wchar_t,decltype(&CoTaskMemFree)>(local_name,CoTaskMemFree);
	std::array<wchar_t,2048> mapped{};DWORD m=DWORD(mapped.size());
	if(FAILED(folder)||!local_name||!QueryFullProcessImageNameW(GetCurrentProcess(),0,mapped.data(),&m)||m>=mapped.size())return {};
	const std::wstring local(local_name), install=local+LR"(\Programs\AuroraFox)";
	if(local.size()<4||local.size()>1024||local[0]<L'A'||local[0]>L'Z'||local[1]!=L':'||
		local[2]!=L'\\'||local.back()==L'\\'||local.find_first_of(L"/:",2)!=std::wstring::npos)return {};
	if(std::wstring_view(mapped.data(),m)!=install+LR"(\AuroraFox.exe)") {
		// Different directory is not managed update authority. Keep all
		// recovery/activation paths exact to the default root. Recognize only
		// an installed legacy root and verified global absence, not an EXE
		// copy, an alias, or a guessed absence under the different path.
		if(!presence_only||source)return {};
		auto facts=std::unique_ptr<Impl>(new(std::nothrow) Impl);
		if(!facts)return {};
		facts->pinned_origin=KnownInstalledRootIdentity::inspect_registered_current();
		if(!facts->pinned_origin||facts->pinned_origin->identity_result()!=
				trenvoq_ordinary_root_identity::Match::same_installed_object||
				!KnownInstalledRootIdentity::local_managed_workspace_is_absent(local))return {};
		return std::unique_ptr<OrdinaryRootRecovery>(new(std::nothrow)
				OrdinaryRootRecovery(std::move(facts),RootRecoveryDecision::verified_no_selector));
	}
	const std::wstring root=LR"(\\?\)"+install, image=root+LR"(\AuroraFox.exe)",
		peer=LR"(\\?\)"+local+LR"(\TRENVOQ.ManagedUpdate)";
	auto v=std::unique_ptr<Impl>(new(std::nothrow) Impl);
	if(!v)return {};
	if(probing) {
		v->pinned_origin=KnownInstalledRootIdentity::inspect_current();
		if(!v->pinned_origin||v->pinned_origin->identity_result()!=
				trenvoq_ordinary_root_identity::Match::same_installed_object)return {};
	}
	const auto absent=[](const std::wstring &name) {
		return GetFileAttributesW(name.c_str())==INVALID_FILE_ATTRIBUTES&&GetLastError()==ERROR_FILE_NOT_FOUND;
	};
	const auto clean=[&](bool outside_workspace,bool live_lease) {
		using namespace trenvoq_ordinary_prior;
		if(!v->pinned_origin||!proves_absence(v->pinned_origin->identity_result(),MissingState::exact_file_not_found,
				outside_workspace,live_lease))return std::unique_ptr<OrdinaryRootRecovery>();
		return std::unique_ptr<OrdinaryRootRecovery>(new(std::nothrow)
				OrdinaryRootRecovery(std::move(v),RootRecoveryDecision::verified_no_selector));
	};
	Pin legacy;
	BY_HANDLE_FILE_INFORMATION before{},root_id{},peer_id{};
	if(!v||pin(v->root,root,true)!=ERROR_SUCCESS||!identify(v->root,root,true,root_id)||
		pin(legacy,image,false)!=ERROR_SUCCESS||!identify(legacy,image,false,before)||
		!only_default_stream(legacy)||!length(before)||length(before)>256u*1024u*1024u||
		before.dwVolumeSerialNumber!=root_id.dwVolumeSerialNumber)return {};
	const DWORD volume=root_id.dwVolumeSerialNumber;
	if(probing&&!source&&absent(peer))return clean(true,false);
	// Never infer absence from a different EXE-hash namespace in an existing
	// managed workspace. Maintenance startup requires the entire peer absent.
	if(!trenvoq_ordinary_prior::permits_private_workspace(version_scope))return {};
	const auto private_dir=[&](Pin &item,const std::wstring &name){
		return hold_directory(item,name,volume)&&private_owner_acl(item,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE);
	};
	std::array<wchar_t,4096> guid{};
	const DWORD count=GetFinalPathNameByHandleW(v->root.h,guid.data(),DWORD(guid.size()),FILE_NAME_NORMALIZED|VOLUME_NAME_GUID);
	if(!count||count>=guid.size()||std::wstring_view(guid.data(),count).substr(0,11)!=LR"(\\?\Volume{)")return {};
	const int bytes=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,guid.data(),int(count),nullptr,0,nullptr,nullptr);
	if(bytes<=0||bytes>4096)return {};
	std::string canonical(size_t(bytes),'\0');
	if(WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,guid.data(),int(count),canonical.data(),bytes,nullptr,nullptr)!=bytes)return {};
	const auto sha=digest(legacy,length(before)).ascii();
	const auto message=preparation_namespace_message(canonical,
		{volume,root_id.nFileIndexHigh,root_id.nFileIndexLow},std::string_view(sha.get_data(),sha.length()));
	if(message.empty())return {};
	const auto suffix=bytes_sha256(reinterpret_cast<const uint8_t*>(message.data()),DWORD(message.size())).ascii();
	if(suffix.length()!=64)return {};
	const auto workspace=peer+LR"(\tq-prep-)"+std::wstring(suffix.get_data(),suffix.get_data()+suffix.length());
	if(!private_dir(v->peer,peer)||!identify(v->peer,peer,true,peer_id))return {};
	if(probing&&!source&&absent(workspace))return clean(true,false);
	const auto lease_path=workspace+LR"(\owner.lease)";
	if(source) {
		const auto &original=source->held;
		BY_HANDLE_FILE_INFORMATION original_ws{},actual_ws{},lease_a{},lease_b{};
		if(!original||original->path!=workspace||original->volume!=volume||
			!identify(original->workspace,workspace,true,original_ws)||
			!DuplicateHandle(GetCurrentProcess(),original->workspace.h,GetCurrentProcess(),&v->workspace.h,0,FALSE,DUPLICATE_SAME_ACCESS)||
			!identify(v->workspace,workspace,true,actual_ws)||!same_file(original_ws,actual_ws)||
			!ordinary_case(v->workspace)||!private_owner_acl(v->workspace,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)||!identify(original->lease,lease_path,false,lease_a)||
			!DuplicateHandle(GetCurrentProcess(),original->lease.h,GetCurrentProcess(),&v->lease.h,0,FALSE,DUPLICATE_SAME_ACCESS)||
			!identify(v->lease,lease_path,false,lease_b)||!same_file(lease_a,lease_b)||
			CompareFileTime(&lease_a.ftCreationTime,&lease_b.ftCreationTime)!=0)return {};
	} else {
		if(!private_dir(v->workspace,workspace))return {};
		// Different process after restart: acquire the existing exclusive
		// lease once. Same checked authority also permits future recovery.
		v->lease.h=CreateFileW(lease_path.c_str(),GENERIC_READ|GENERIC_WRITE|READ_CONTROL|SYNCHRONIZE,0,
			nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
	}
	BY_HANDLE_FILE_INFORMATION lease_id{};
	if(!identify(v->lease,lease_path,false,lease_id)||lease_id.dwVolumeSerialNumber!=volume||
		!only_default_stream(v->lease)||!private_owner_acl(v->lease,0))return {};
	const auto lease_intact=[&](){
		BY_HANDLE_FILE_INFORMATION now{};
		if(!identify(v->lease,lease_path,false,now)||!same_file(now,lease_id)||
			CompareFileTime(&now.ftCreationTime,&lease_id.ftCreationTime)!=0)return false;
		using Query=NTSTATUS (NTAPI *)(HANDLE,PIO_STATUS_BLOCK,void*,ULONG,FILE_INFORMATION_CLASS);
		const auto mod=GetModuleHandleW(L"ntdll.dll");
		const auto query=mod?reinterpret_cast<Query>(GetProcAddress(mod,"NtQueryInformationFile")):nullptr;
		ULONG access=0;IO_STATUS_BLOCK io{};
		constexpr ULONG need=FILE_READ_DATA|FILE_WRITE_DATA|READ_CONTROL|SYNCHRONIZE;
		if(!query||query(v->lease.h,&io,&access,sizeof(access),static_cast<FILE_INFORMATION_CLASS>(8))!=0||
			io.Information!=sizeof(access)||(access&need)!=need)return false;
		for(DWORD a:{DWORD(FILE_READ_DATA),DWORD(FILE_WRITE_DATA)}) {
			Pin other;other.h=CreateFileW(lease_path.c_str(),a,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
				nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
			if(other.h!=INVALID_HANDLE_VALUE||GetLastError()!=ERROR_SHARING_VIOLATION)return false;
		}
		return true;
	};
	if(!lease_intact())return {};
	const auto read=[&](Pin &f,const std::wstring &name,PackedByteArray &data,uint64_t limit) {
		f.h=CreateFileW(name.c_str(),GENERIC_READ|READ_CONTROL,FILE_SHARE_READ,nullptr,OPEN_EXISTING,
			FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
		BY_HANDLE_FILE_INFORMATION a{},b{};
		if(!identify(f,name,false,a)||a.dwVolumeSerialNumber!=volume||!length(a)||length(a)>limit||
			!only_default_stream(f)||!private_owner_acl(f,0)||data.resize(length(a))!=OK)return false;
		DWORD got=0;
		return ReadFile(f.h,data.ptrw(),DWORD(data.size()),&got,nullptr)&&got==data.size()&&
			identify(f,name,false,b)&&same_file(a,b)&&length(a)==length(b)&&CompareFileTime(&a.ftLastWriteTime,&b.ftLastWriteTime)==0;
	};
	const auto view=[](const PackedByteArray &b){return std::string_view(reinterpret_cast<const char*>(b.ptr()),b.size());};
	PackedByteArray active;
	Record record;
	const auto active_path=workspace+LR"(\active)";
	if(probing&&absent(active_path)&&lease_intact())return clean(false,true);
	if(presence_only)return {}; // Any present, unreadable or uncertain selector is HOLD; do not read payload.
	if(!read(v->active,active_path,active,255)||!decode(view(active),record))return {};
	BY_HANDLE_FILE_INFORMATION initial_trial{};
	if(recovering&&(record.phase!=Phase::trial||!identify(v->active,active_path,false,initial_trial)||
			initial_trial.dwVolumeSerialNumber!=volume||initial_trial.nNumberOfLinks!=1))return {};
	const auto previous_manifest=digest_hex(record.previous),next_manifest=digest_hex(record.next);
	const std::string next_slot(record.slot.begin(),record.slot.end());
	const auto widen=[](std::string_view t){return std::wstring(t.begin(),t.end());};
	const auto metadata=workspace+L"\\"+std::wstring(metadata_leaf), catalog=metadata+L"\\"+widen(next_manifest);
	if(!private_dir(v->metadata,metadata)||!private_dir(v->directory,catalog))return {};
	const auto &names=catalog_leaves;
	WIN32_FIND_DATAW entry{};
	const auto listing=FindFirstFileW((catalog+LR"(\*)").c_str(),&entry);
	if(listing==INVALID_HANDLE_VALUE)return {};
	unsigned seen=0;bool exact=true;
	do {
		const std::wstring_view leaf(entry.cFileName);
		if(leaf==L"."||leaf==L"..")continue;
		const auto at=std::find_if(names.begin(),names.end(),[&](std::wstring_view n){return leaf==n;});
		if(at==names.end()||(entry.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))) {
			exact=false;break;
		}
		const auto bit=1u<<unsigned(at-names.begin());
		if(seen&bit){exact=false;break;}
		seen|=bit;
	}while(FindNextFileW(listing,&entry));
	const auto list_status=GetLastError();FindClose(listing);
	if(!exact||list_status!=ERROR_NO_MORE_FILES||seen!=63)return {};
	std::array<PackedByteArray,6> docs;
	for(unsigned i=0;i<docs.size();++i)
		if(!read(v->catalogs[i],catalog+L"\\"+std::wstring(names[i]),docs[i],i%2?512u:i==4?16384u:8u*1024u*1024u)||
			(i%2&&docs[i].size()!=512))return {};
	const auto hash=[&](const PackedByteArray &b){return bytes_sha256(b.ptr(),DWORD(b.size())).ascii();};
	const auto bridge_hash=hash(docs[0]),target_hash=hash(docs[2]);
	if(std::string_view(bridge_hash.get_data(),bridge_hash.length())!=previous_manifest||
		std::string_view(target_hash.get_data(),target_hash.length())!=next_manifest)return {};
	for(unsigned i=0;i<docs.size();i+=2)
		if(!trenvoq_release_trust::verify_detached_signature(docs[i],docs[i+1]))return {};
	DetachedDispatcherDescriptor desc;
	if(!DescriptorReader(view(docs[4])).read(desc,DescriptorPurpose::retained_cache))return {};
	owner_inventory::ApprovedOrdinaryTarget approved;
	owner_inventory::CandidateRows rows;
	if(!owner_inventory::rebind_ordinary_approved_documents(view(docs[0]),view(docs[2]),desc,next_manifest,desc.target_version,approved)||
		!owner_inventory::matches(view(docs[0]),view(docs[2]),desc,next_manifest,
			std::string_view(sha.get_data(),sha.length()),length(before),&rows,&approved))return {};
	// Factory re-pins exact current installed ancestry and mapped bridge
	// helper as well as independently re-verifying all official documents.
	v->authority=SignedOwnerInventoryPins::prepare_ordinary_owner_from_signed_offer(docs[0],docs[1],docs[2],docs[3],
		docs[4],docs[5],String::utf8(desc.target_version.data(),desc.target_version.size()));
	if(!v->authority)return {};
	if(recovering) {
		// All six official envelopes and the independently signed installed
		// predecessor have already been verified above. Do not require the
		// interrupted candidate to be healthy to restore that prior root.
		BY_HANDLE_FILE_INFORMATION current{},workspace_now{},current_trial{};
		if(!lease_intact()||!identify(v->workspace,workspace,true,workspace_now)||
				workspace_now.dwVolumeSerialNumber!=volume||
				!identify(v->active,active_path,false,current_trial)||!same_file(initial_trial,current_trial)||
				length(initial_trial)!=length(current_trial)||
				CompareFileTime(&initial_trial.ftCreationTime,&current_trial.ftCreationTime)!=0||
				CompareFileTime(&initial_trial.ftLastWriteTime,&current_trial.ftLastWriteTime)!=0||
				!identify(legacy,image,false,current)||!same_file(current,before)||length(current)!=length(before)||
				CompareFileTime(&current.ftLastWriteTime,&before.ftLastWriteTime)!=0)return {};
		v->first_trial_only=true;
		v->workspace_path=workspace;v->workspace_id=workspace_now;v->lease_id=lease_id;
		v->trial_id=current_trial;v->recovered_trial=record;
		v->old_image_path=image;v->old_image_id=current;
		v->verified_old_image.h=legacy.h;legacy.h=INVALID_HANDLE_VALUE;
		return std::unique_ptr<OrdinaryRootRecovery>(new(std::nothrow)
				OrdinaryRootRecovery(std::move(v),RootRecoveryDecision::verified_previous_only));
	}
	const auto generations=workspace+LR"(\.tq-generations)", next=generations+L"\\"+widen(next_slot);
	if(!private_dir(v->generations,generations)||!private_dir(v->slot,next)||
		!private_dir(v->api,next+LR"(\api)")||!private_dir(v->computer,next+LR"(\computer)"))return {};
	for(unsigned i=0;i<rows.rows.size();++i) {
		const auto &want=rows.rows[i];
		const auto file=next+L"\\"+widen(owner_inventory::paths[i]);
		auto local_file=file;std::replace(local_file.begin(),local_file.end(),L'/',L'\\');
		auto &p=v->files[i];auto &info=v->exact_files[i];
		p.h=CreateFileW(local_file.c_str(),GENERIC_READ|READ_CONTROL,FILE_SHARE_READ,nullptr,OPEN_EXISTING,
			FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
		if(!identify(p,local_file,false,info)||info.dwVolumeSerialNumber!=volume||
			!private_owner_acl(p,0)||!only_default_stream(p)||length(info)!=want.size||
			!matches_hex(digest(p,want.size),want.sha))return {};
	}
	BY_HANDLE_FILE_INFORMATION now{};
	if(!identify(legacy,image,false,now)||!same_file(now,before)||length(now)!=length(before)||
		CompareFileTime(&now.ftLastWriteTime,&before.ftLastWriteTime)!=0||!lease_intact())return {};
	if(record.phase==Phase::known_good&&!source) {
		v->owns_restart_snapshot=true;
		BY_HANDLE_FILE_INFORMATION workspace_now{},active_now{};
		if(!identify(v->workspace,workspace,true,workspace_now)||
				workspace_now.dwVolumeSerialNumber!=volume||
				!identify(v->active,active_path,false,active_now)||
				active_now.dwVolumeSerialNumber!=volume||active_now.nNumberOfLinks!=1)return {};
		v->workspace_path=workspace;
		v->workspace_id=workspace_now;
		v->lease_id=lease_id;
		v->committed_active_id=active_now;
		v->generation_path=next;
		v->committed_image_sha=rows.rows[0].sha;
		v->old_image_path=image;
		v->old_image_id=now;
		v->verified_old_image.h=legacy.h;legacy.h=INVALID_HANDLE_VALUE;
		v->exact_signed_documents=std::move(docs);
	}
	v->previous_manifest=previous_manifest;
	v->next_manifest=next_manifest;
	v->next_slot=next_slot;
	return std::unique_ptr<OrdinaryRootRecovery>(new(std::nothrow) OrdinaryRootRecovery(std::move(v),
		record.phase==Phase::trial?RootRecoveryDecision::verified_previous_only:RootRecoveryDecision::verified_candidate_for_launcher));
}

bool OrdinaryRootRecovery::exact_committed_resources_live() const {
	return held&&decision==RootRecoveryDecision::verified_candidate_for_launcher&&committed_resources_live(*held);
}

bool OrdinaryRootRecovery::committed_resources_live(const Impl &scope) {
	if(!scope.owns_restart_snapshot||!scope.authority||scope.generation_path.empty()||scope.workspace_path.empty())return false;
	const auto unchanged=[](const Pin &pin,const std::wstring &name,const BY_HANDLE_FILE_INFORMATION &wanted){
		BY_HANDLE_FILE_INFORMATION actual{};
		return identify(pin,name,false,actual)&&same_file(actual,wanted)&&
			length(actual)==length(wanted)&&actual.nNumberOfLinks==wanted.nNumberOfLinks&&
			CompareFileTime(&actual.ftCreationTime,&wanted.ftCreationTime)==0&&
			CompareFileTime(&actual.ftLastWriteTime,&wanted.ftLastWriteTime)==0;
	};
	BY_HANDLE_FILE_INFORMATION workspace{};
	if(!identify(scope.workspace,scope.workspace_path,true,workspace)||!same_file(workspace,scope.workspace_id)||
			!unchanged(scope.lease,scope.workspace_path+LR"(\owner.lease)",scope.lease_id)||
			!unchanged(scope.active,scope.workspace_path+LR"(\active)",scope.committed_active_id)||
			!unchanged(scope.verified_old_image,scope.old_image_path,scope.old_image_id))return false;
	for(unsigned i=0;i<scope.files.size();++i) {
		const auto row=owner_inventory::paths[i];
		std::wstring exact=scope.generation_path+L"\\"+std::wstring(row.begin(),row.end());
		std::replace(exact.begin(),exact.end(),L'/',L'\\');
		if(!unchanged(scope.files[i],exact,scope.exact_files[i]))return false;
	}
	for(unsigned i=0;i<scope.exact_signed_documents.size();++i)
		if(scope.catalogs[i].h==INVALID_HANDLE_VALUE||scope.exact_signed_documents[i].is_empty())return false;
	return true;
}

std::unique_ptr<OrdinaryRootRecovery::Impl> OrdinaryRootRecovery::take_committed_resources() {
	// Consume even on failure. There is no retry against cached evidence
	// and no second owner object that could retain this exclusive lease.
	if(!exact_committed_resources_live()){held.reset();return {};}
	return std::move(held);
}
