// Windows-only private candidate observer, outside all review macros.
namespace {
std::atomic_bool probation_attempted=false;
bool probation_birth(HANDLE p,uint64_t &v) {
	FILETIME b{},e{},k{},u{};
	if(!GetProcessTimes(p,&b,&e,&k,&u))return false;
	v=(uint64_t(b.dwHighDateTime)<<32)|b.dwLowDateTime;return v!=0;
}
bool probation_path(HANDLE p,std::wstring &path) {
	std::array<wchar_t,32768> buf{};DWORD cap=DWORD(buf.size());
	if(!QueryFullProcessImageNameW(p,0,buf.data(),&cap)||cap<7||cap>=buf.size())return false;
	path.assign(buf.data(),cap);
	if(path.rfind(L"\\\\?\\",0)!=0)path=L"\\\\?\\"+path;
	return path.size()>=8&&path[5]==L':'&&path[6]==L'\\';
}
bool probation_io(HANDLE pipe,HANDLE owner,uint8_t *p,size_t n,ULONGLONG until,bool emit) {
	Pin event;event.h=CreateEventW(nullptr,TRUE,FALSE,nullptr);
	if(!event.h){event.h=INVALID_HANDLE_VALUE;return false;}
	for(size_t i=0;i<n;) {
		const auto now=GetTickCount64();
		if(now>=until||WaitForSingleObject(owner,0)!=WAIT_TIMEOUT)return false;
		ResetEvent(event.h);OVERLAPPED job{};job.hEvent=event.h;
		DWORD done=0,amount=DWORD(std::min<size_t>(n-i,4096));
		const BOOL ok=emit?WriteFile(pipe,p+i,amount,&done,&job):ReadFile(pipe,p+i,amount,&done,&job);
		if(!ok) {
			if(GetLastError()!=ERROR_IO_PENDING)return false;
			HANDLE wait[]={event.h,owner};
			if(WaitForMultipleObjects(2,wait,FALSE,DWORD(until-now))!=WAIT_OBJECT_0){
				CancelIoEx(pipe,&job);GetOverlappedResult(pipe,&job,&done,TRUE);return false;
			}
			if(!GetOverlappedResult(pipe,&job,&done,FALSE))return false;
		}
		if(!done||done>amount)return false;
		i+=done;
	}
	return true;
}
struct OrdinaryCandidatePeer {
	Pin pipe,owner,image,selector,original_lease;
	BY_HANDLE_FILE_INFORMATION image_id{},selector_id{};
	std::wstring path,workspace,original_root;
	std::string manifest,image_sha;
	PackedByteArray signed_bridge,bridge_signature;
	trenvoq_probation::Challenge binding{};
	trenvoq_probation::Locator accepted_locator{};
	uint64_t bytes=0,owner_birth=0,child_birth=0,until=0;
	DWORD owner_pid=0,child_pid=0;
};
bool accept_ordinary_candidate(bool main,OrdinaryCandidatePeer &accepted) {
	using namespace trenvoq_probation;
	std::wstring self;
	if(!probation_path(GetCurrentProcess(),self))return false;
	const auto marker=self.rfind(L"\\.tq-generations\\");
	if(marker==std::wstring::npos)return false;
	const auto root=self.substr(0,marker),store=root+L"\\.tq-generations";
	const auto dir_start=store.size()+1;
	if(self.size()!=dir_start+27+14||self.substr(dir_start+27)!=L"\\AuroraFox.exe")return false;
	std::string own_slot;for(wchar_t c:self.substr(dir_start,27)){if(c>127)return false;own_slot+=char(c);}
	BOOL job=FALSE;
	if(!slot(own_slot)||!IsProcessInJob(GetCurrentProcess(),nullptr,&job)||!job)return false;
	const ULONGLONG until=GetTickCount64()+12000;
	const HANDLE input=GetStdHandle(STD_INPUT_HANDLE);
	Locator launch{};DWORD avail=0,got=0;
	if(!input||input==INVALID_HANDLE_VALUE||GetFileType(input)!=FILE_TYPE_PIPE)return false;
	// The parent prefills and closes the locator pipe while the child is
	// suspended. Never consume a probation locator on the Main entry (or
	// vice versa); early startup otherwise makes the wrong lane win.
	DWORD peeked=0;
	if(!PeekNamedPipe(input,launch.data(),DWORD(launch.size()),&peeked,&avail,nullptr)||
			avail!=launch.size()||peeked!=launch.size()||!(main?main_locator(launch):locator(launch))||
			!ReadFile(input,launch.data(),DWORD(launch.size()),&got,nullptr)||got!=launch.size()||
			!(main?main_locator(launch):locator(launch)))return false;
	const wchar_t hx[]=L"0123456789abcdef";
	std::wstring route=main?LR"(\\.\pipe\trenvoq-owned-candidate-main-)":LR"(\\.\pipe\trenvoq-owned-candidate-ordinary-)";
	for(size_t i=4;i<launch.size();++i){route+=hx[launch[i]>>4];route+=hx[launch[i]&15];}
	Pin pipe;pipe.h=CreateFileW(route.c_str(),GENERIC_READ|GENERIC_WRITE,0,nullptr,OPEN_EXISTING,
		FILE_FLAG_OVERLAPPED|SECURITY_SQOS_PRESENT|SECURITY_IDENTIFICATION,nullptr);
	if(pipe.h==INVALID_HANDLE_VALUE)return false;
	ULONG owner_pid=0;
	if(!GetNamedPipeServerProcessId(pipe.h,&owner_pid)||!owner_pid||owner_pid==GetCurrentProcessId())return false;
	Pin owner;owner.h=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION|SYNCHRONIZE,FALSE,owner_pid);
	if(!owner.h){owner.h=INVALID_HANDLE_VALUE;return false;}
	uint64_t ob=0,cb=0;std::wstring owner_path;
	if(!probation_birth(owner.h,ob)||!probation_birth(GetCurrentProcess(),cb)||!probation_path(owner.h,owner_path))return false;
	// The production parent additionally holds independent installed/root and
	// staged-file pins. The candidate independently verifies mapped images.
	const auto peer_live=[&](){ULONG p=0;return WaitForSingleObject(owner.h,0)==WAIT_TIMEOUT&&GetNamedPipeServerProcessId(pipe.h,&p)&&p==owner_pid;};
	Pin parent_exe,child_exe,store_pin,dir_pin;
	BY_HANDLE_FILE_INFORMATION old{},candidate{},again{};
	if(pin(parent_exe,owner_path,false)!=ERROR_SUCCESS||pin(child_exe,self,false)!=ERROR_SUCCESS||
		!identify(parent_exe,owner_path,false,old)||!identify(child_exe,self,false,candidate)||
		same_file(old,candidate)||candidate.dwVolumeSerialNumber!=old.dwVolumeSerialNumber||
		!only_default_stream(parent_exe)||!only_default_stream(child_exe)||
		!length(old)||!length(candidate)||length(old)>256u*1024u*1024u||length(candidate)>256u*1024u*1024u||
		!hold_directory(store_pin,store,old.dwVolumeSerialNumber)||
		!hold_directory(dir_pin,self.substr(0,dir_start+27),old.dwVolumeSerialNumber)||
		!private_owner_acl(store_pin,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)||
		!private_owner_acl(dir_pin,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE))return false;
	Challenge ch{};
	if(!probation_io(pipe.h,owner.h,ch.data(),ch.size(),until,false)||
		!(main?main_challenge(ch,launch,owner_pid,ob,GetCurrentProcessId(),cb,own_slot):
				challenge(ch,launch,owner_pid,ob,GetCurrentProcessId(),cb,own_slot)))return false;
	std::array<PackedByteArray,6> docs;
	for(unsigned i=0;i<docs.size();++i){
		const auto n=i%2?512u:uint32_t(le(ch.data()+72+(i/2)*4,4));
		if(docs[i].resize(n)!=OK||!probation_io(pipe.h,owner.h,docs[i].ptrw(),n,until,false))return false;
	}
	for(unsigned i=0;i<docs.size();i+=2)
		if(!trenvoq_release_trust::verify_detached_signature(docs[i],docs[i+1]))return false;
	const auto view=[](const PackedByteArray &b){return std::string_view(reinterpret_cast<const char*>(b.ptr()),b.size());};
	const auto sha=bytes_sha256(docs[2].ptr(),DWORD(docs[2].size())).ascii();
	const auto old_sha=digest(parent_exe,length(old)).ascii(),own_sha=digest(child_exe,length(candidate)).ascii();
	const auto version=own_version().ascii();
	const std::string_view manifest(sha.get_data(),sha.length()),o(old_sha.get_data(),old_sha.length()),
		c(own_sha.get_data(),own_sha.length()),v(version.get_data(),version.length());
	DetachedDispatcherDescriptor desc;
	owner_inventory::ApprovedOrdinaryTarget approved;
	owner_inventory::CandidateRows exact;
	if(!DescriptorReader(view(docs[4])).read(desc,DescriptorPurpose::retained_cache)||
		!owner_inventory::rebind_ordinary_approved_documents(view(docs[0]),view(docs[2]),desc,manifest,v,approved)||
		!owner_inventory::matches(view(docs[0]),view(docs[2]),desc,manifest,o,length(old),&exact,&approved)||
		exact.rows[0].sha!=c||exact.rows[0].size!=length(candidate)||
		!identify(child_exe,self,false,again)||!same_file(candidate,again)||length(candidate)!=length(again)||!peer_live())return false;

	if(main) {
		// The root process path and workspace are fixed by OS-known installer
		// placement and the signed predecessor, not environment or a locator.
		PWSTR local_name=nullptr;
		const auto folder=SHGetKnownFolderPath(trenvoq_ordinary_known_folder::local_app_data<GUID>(),KF_FLAG_DONT_VERIFY,nullptr,&local_name);
		const auto local_guard=std::unique_ptr<wchar_t,decltype(&CoTaskMemFree)>(local_name,CoTaskMemFree);
		if(FAILED(folder)||!local_name)return false;
		const std::wstring local(local_name), normal_root=LR"(\\?\)"+local+LR"(\Programs\AuroraFox)";
		if(local.size()<4||local.size()>1024||local[1]!=L':'||local[2]!=L'\\'||
				owner_path!=normal_root+LR"(\AuroraFox.exe)")return false;
		Pin install;
		BY_HANDLE_FILE_INFORMATION installed{};
		if(!hold_directory(install,normal_root,old.dwVolumeSerialNumber)||!identify(install,normal_root,true,installed))return false;
		std::array<wchar_t,4096> name{};
		const DWORD count=GetFinalPathNameByHandleW(install.h,name.data(),DWORD(name.size()),FILE_NAME_NORMALIZED|VOLUME_NAME_GUID);
		if(!count||count>=name.size()||std::wstring_view(name.data(),count).substr(0,11)!=LR"(\\?\Volume{)")return false;
		const int len=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,name.data(),int(count),nullptr,0,nullptr,nullptr);
		if(len<=0||len>4096)return false;
		std::string canonical(size_t(len),'\0');
		if(WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,name.data(),int(count),canonical.data(),len,nullptr,nullptr)!=len)return false;
		const auto tuple=preparation_namespace_message(canonical,
				{installed.dwVolumeSerialNumber,installed.nFileIndexHigh,installed.nFileIndexLow},o);
		if(tuple.empty())return false;
		const auto suffix=bytes_sha256(reinterpret_cast<const uint8_t*>(tuple.data()),DWORD(tuple.size())).ascii();
		const std::wstring peer=LR"(\\?\)"+local+LR"(\TRENVOQ.ManagedUpdate)";
		if(suffix.length()!=64||root!=peer+LR"(\tq-prep-)"+std::wstring(suffix.get_data(),suffix.get_data()+suffix.length()))return false;
		Pin held_peer,workspace_pin;
		if(!hold_directory(held_peer,peer,old.dwVolumeSerialNumber)||!hold_directory(workspace_pin,root,old.dwVolumeSerialNumber)||
				!private_owner_acl(held_peer,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)||
				!private_owner_acl(workspace_pin,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE))return false;
		// The original owner installed the noninheritable same-access
		// duplicate into THIS exact suspended image before ResumeThread.
		// A numeric locator is not trusted before the authenticated root
		// channel and exact private object/granted-access checks below.
		const auto lease_path=root+LR"(\owner.lease)";
		const HANDLE borrowed=reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(le(ch.data()+84,8)));
		BY_HANDLE_FILE_INFORMATION lease_id{},held_id{};
		DWORD flags=0;
		const auto native=GetModuleHandleW(L"ntdll.dll");
		using NtQuery=NTSTATUS (NTAPI *)(HANDLE,PIO_STATUS_BLOCK,PVOID,ULONG,FILE_INFORMATION_CLASS);
		const auto query=native?reinterpret_cast<NtQuery>(GetProcAddress(native,"NtQueryInformationFile")):nullptr;
		IO_STATUS_BLOCK io{};ULONG granted=0;
		constexpr ULONG custody=FILE_READ_DATA|FILE_WRITE_DATA|READ_CONTROL|SYNCHRONIZE;
		if(!query||!GetHandleInformation(borrowed,&flags)||(flags&HANDLE_FLAG_INHERIT)||
				!DuplicateHandle(GetCurrentProcess(),borrowed,GetCurrentProcess(),&accepted.original_lease.h,0,FALSE,DUPLICATE_SAME_ACCESS)||
				query(accepted.original_lease.h,&io,&granted,sizeof(granted),static_cast<FILE_INFORMATION_CLASS>(8))!=0||
				io.Information!=sizeof(granted)||(granted&custody)!=custody||
				!identify(accepted.original_lease,lease_path,false,lease_id)||lease_id.dwVolumeSerialNumber!=old.dwVolumeSerialNumber||
				lease_id.nNumberOfLinks!=1||!private_owner_acl(accepted.original_lease,0)||!only_default_stream(accepted.original_lease))return false;
		for(DWORD right:{DWORD(FILE_READ_DATA),DWORD(FILE_WRITE_DATA)}) {
			Pin probe;
			probe.h=CreateFileW(lease_path.c_str(),right,7,nullptr,OPEN_EXISTING,
					FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
			if(probe.h!=INVALID_HANDLE_VALUE||GetLastError()!=ERROR_SHARING_VIOLATION)return false;
		}
		if(!identify(accepted.original_lease,lease_path,false,held_id)||!same_file(lease_id,held_id)||
				CompareFileTime(&lease_id.ftCreationTime,&held_id.ftCreationTime)!=0||!peer_live())return false;
		// Only release the raw slot now that its exact local binding was
		// checked. All denied paths let the owned Job reclaim the locator.
		if(!CloseHandle(borrowed))return false;
		const auto active=root+LR"(\active)";
		accepted.selector.h=CreateFileW(active.c_str(),GENERIC_READ|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_DELETE,
				nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
		BY_HANDLE_FILE_INFORMATION active_id{},unchanged{};
		if(!identify(accepted.selector,active,false,active_id)||active_id.dwVolumeSerialNumber!=old.dwVolumeSerialNumber||
				active_id.nNumberOfLinks!=1||length(active_id)<1||length(active_id)>trenvoq_ordinary_selector::limit||
				!only_default_stream(accepted.selector)||!private_owner_acl(accepted.selector,0))return false;
		std::string active_bytes(std::size_t(length(active_id)),'\0');DWORD read=0;
		const auto bridge_hash=bytes_sha256(docs[0].ptr(),docs[0].size()).ascii();
		trenvoq_ordinary_selector::Record record{};
		if(!ReadFile(accepted.selector.h,active_bytes.data(),DWORD(active_bytes.size()),&read,nullptr)||read!=active_bytes.size()||
				!identify(accepted.selector,active,false,unchanged)||!same_file(active_id,unchanged)||
				CompareFileTime(&active_id.ftLastWriteTime,&unchanged.ftLastWriteTime)!=0||
				!trenvoq_ordinary_selector::decode(active_bytes,record)||
				trenvoq_ordinary_selector::digest_hex(record.previous)!=std::string_view(bridge_hash.get_data(),bridge_hash.length())||
				trenvoq_ordinary_selector::digest_hex(record.next)!=manifest||
				std::string_view(record.slot.data(),record.slot.size())!=own_slot||
				(ch[71]==2)!=(record.phase==trenvoq_ordinary_selector::Phase::trial)||!peer_live())return false;
		const auto user=OS::get_singleton()->get_user_data_dir().replace("/","\\").utf16();
		std::wstring actual;
		for(int i=0;i<user.length();++i)actual+=wchar_t(user[i]);
		std::wstring expected_profile;
		if(ch[71]==2) {
			expected_profile=root.substr(4)+LR"(\.tq-dispatcher-scratch\Godot\app_userdata\AuroraFox)";
		} else {
			const GUID roaming={0x3eb685db,0x65f9,0x4cf6,{0xa0,0x3a,0xe3,0xef,0x65,0x72,0x9f,0x3d}};
			PWSTR roam_name=nullptr;
			const auto r=SHGetKnownFolderPath(roaming,KF_FLAG_DONT_VERIFY,nullptr,&roam_name);
			const auto roam_guard=std::unique_ptr<wchar_t,decltype(&CoTaskMemFree)>(roam_name,CoTaskMemFree);
			if(FAILED(r)||!roam_name)return false;
			expected_profile=std::wstring(roam_name)+LR"(\Godot\app_userdata\AuroraFox)";
		}
		if(actual!=expected_profile)return false;
		accepted.selector_id=active_id;
		accepted.workspace=root;
		accepted.original_root=normal_root.substr(4);
		accepted.signed_bridge=std::move(docs[0]);
		accepted.bridge_signature=std::move(docs[1]);
	}
	const auto move_pin=[](Pin &to,Pin &from){to.h=from.h;from.h=INVALID_HANDLE_VALUE;};
	move_pin(accepted.pipe,pipe);move_pin(accepted.owner,owner);move_pin(accepted.image,child_exe);
	accepted.image_id=candidate;accepted.path=std::move(self);accepted.manifest=manifest;
	accepted.image_sha=c;accepted.binding=ch;accepted.accepted_locator=launch;accepted.bytes=length(candidate);
	accepted.owner_birth=ob;accepted.child_birth=cb;accepted.owner_pid=owner_pid;
	accepted.child_pid=GetCurrentProcessId();accepted.until=until;
	return true;
}
}

bool ordinary_candidate_probation_receipt_once() {
	using namespace trenvoq_probation;
	if(probation_attempted.exchange(true))return false;
	auto *tree=SceneTree::get_singleton();
	auto *scene=tree?tree->get_current_scene():nullptr;
	if(!scene||scene->get_scene_file_path()!="res://startup/windows_generation_boot.tscn"||!scene->is_ready())return false;
	OrdinaryCandidatePeer peer;
	if(!accept_ordinary_candidate(false,peer))return false;
	Receipt out{};
	if(!receipt(out,peer.binding,peer.manifest,peer.image_sha,peer.bytes)||
			!probation_io(peer.pipe.h,peer.owner.h,out.data(),out.size(),peer.until,true))return false;
	const auto hold=GetTickCount64()+3000;
	while(WaitForSingleObject(peer.owner.h,0)==WAIT_TIMEOUT&&GetTickCount64()<hold){
		DWORD bytes=0;ULONG pid=0;
		if(!GetNamedPipeServerProcessId(peer.pipe.h,&pid)||pid!=peer.owner_pid||
				!PeekNamedPipe(peer.pipe.h,nullptr,0,nullptr,&bytes,nullptr)||bytes)break;
		Sleep(5);
	}
	return true;
}
