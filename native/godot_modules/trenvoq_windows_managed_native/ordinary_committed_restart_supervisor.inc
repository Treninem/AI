// Normal native path, intentionally not exposed to Boot, ClassDB or scripts.
// Dormant normal Windows coordinator, never invoked from current Boot.
class OrdinaryCommittedRestartSupervisor final {
	using Resources=OrdinaryRootRecovery::Impl;
	std::unique_ptr<Resources> resources; // Destruct last, after Job and pipe.
	Pin job,reply,child_input,process,thread;
	HANDLE child_lease=nullptr; // Numeric slot in the exact suspended child only.
	DWORD pid=0;
	uint64_t birth=0;
	trenvoq_probation::Locator locator{};
	bool exchange_attempted=false,resume_attempted=false;
	trenvoq_probation::Challenge phase3_challenge{};
	trenvoq_ordinary_main_accept::Expected phase3_expected{};
	OrdinaryCommittedRestartSupervisor()=default;

	static bool make_locator(std::wstring_view address,trenvoq_probation::Locator &out) {
		out={};
		constexpr std::wstring_view prefix=LR"(\\.\pipe\trenvoq-owned-candidate-main-)";
		if(address.size()!=prefix.size()+32||address.substr(0,prefix.size())!=prefix)return false;
		const auto hex=[](wchar_t c)->int {return c>=L'0'&&c<=L'9'?c-L'0':c>=L'a'&&c<=L'f'?10+c-L'a':-1;};
		trenvoq_probation::Locator value{};
		std::memcpy(value.data(),"TQGL",4);
		for(unsigned i=0;i<16;++i) {
			const auto a=hex(address[prefix.size()+i*2]),b=hex(address[prefix.size()+i*2+1]);
			if(a<0||b<0)return false;
			value[4+i]=uint8_t(a*16+b);
		}
		if(!trenvoq_probation::main_locator(value))return false;
		out=value;
		return true;
	}
	bool prepare_private_channels() {
		std::wstring name;
		if(!make_owned_ordinary_cache_server(reply,name,false,false,false,true)||!make_locator(name,locator))return false;
		const HANDLE created=CreateJobObjectW(nullptr,nullptr);
		if(!created)return false;
		job.h=created;
		JOBOBJECT_EXTENDED_LIMIT_INFORMATION wanted{},observed{};
		auto &limits=wanted.BasicLimitInformation;
		limits.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE|JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
		limits.ActiveProcessLimit=1;
		DWORD written=0,job_flags=0;
		if(!SetInformationJobObject(job.h,JobObjectExtendedLimitInformation,&wanted,sizeof(wanted))||
				!QueryInformationJobObject(job.h,JobObjectExtendedLimitInformation,&observed,sizeof(observed),nullptr)||
				observed.BasicLimitInformation.LimitFlags!=limits.LimitFlags||
				observed.BasicLimitInformation.ActiveProcessLimit!=1||
				!GetHandleInformation(job.h,&job_flags)||(job_flags&HANDLE_FLAG_INHERIT))return false;
		Pin write_end;
		// Both parent originals are noninheritable; a future suspended
		// CreateProcess call must duplicate only the read end into its list.
		if(!CreatePipe(&child_input.h,&write_end.h,nullptr,4096))return false;
		DWORD read_flags=0,write_flags=0;
		if(!GetHandleInformation(child_input.h,&read_flags)||(read_flags&HANDLE_FLAG_INHERIT)||
				!GetHandleInformation(write_end.h,&write_flags)||(write_flags&HANDLE_FLAG_INHERIT))return false;
		// Fresh empty anonymous pipe; fixed one locator far below buffer.
		// Write_end closes at return, giving one exact EOF to the child.
		return WriteFile(write_end.h,locator.data(),DWORD(locator.size()),&written,nullptr)&&written==locator.size();
	}
	// Never inherit caller-controlled executable search/profile overrides.
	static bool local_dos_path(std::wstring_view path) {
		return path.size()>=4&&path.size()<MAX_PATH&&path[0]>=L'A'&&path[0]<=L'Z'&&
				path[1]==L':'&&path[2]==L'\\'&&path.back()!=L'\\'&&
				path.find_first_of(L"/:\"\r\n",2)==std::wstring_view::npos;
	}
	static bool folder(const GUID &id,std::wstring &path) {
		PWSTR value=nullptr;
		const HRESULT result=SHGetKnownFolderPath(id,KF_FLAG_DONT_VERIFY,nullptr,&value);
		const auto reclaim=std::unique_ptr<wchar_t,decltype(&CoTaskMemFree)>(value,CoTaskMemFree);
		if(FAILED(result)||!value)return false;
		path=value;
		return local_dos_path(path);
	}
	static bool normal_environment(std::wstring &env) {
		constexpr GUID roaming_id={0x3eb685db,0x65f9,0x4cf6,{0xa0,0x3a,0xe3,0xef,0x65,0x72,0x9f,0x3d}};
		constexpr GUID profile_id={0x5e6c858f,0x0e22,0x4760,{0x9a,0xfe,0xea,0x33,0x17,0xb6,0x71,0x73}};
		std::wstring roaming,local,profile;
		if(!folder(roaming_id,roaming)||!folder(trenvoq_ordinary_known_folder::local_app_data<GUID>(),local)||!folder(profile_id,profile))return false;
		std::array<wchar_t,MAX_PATH> windows{};
		const UINT length=GetWindowsDirectoryW(windows.data(),UINT(windows.size()));
		if(!length||length>=windows.size())return false;
		const std::wstring system(windows.data(),length);
		if(!local_dos_path(system))return false;
		const std::wstring temp=local+LR"(\Temp)";
		if(!local_dos_path(temp))return false;
		env.clear();
		const auto put=[&](std::wstring_view name,std::wstring_view value){env.append(name);env.append(value);env+=L'\0';};
		put(L"APPDATA=",roaming); put(L"LOCALAPPDATA=",local); put(L"PATH=",system+LR"(\System32)");
		put(L"SystemRoot=",system); put(L"TEMP=",temp); put(L"TMP=",temp);
		put(L"USERPROFILE=",profile); put(L"WINDIR=",system); env+=L'\0';
		return true;
	}
	bool exact_owned_candidate_live() const {
		if(!resources||!pid||!birth||GetProcessId(process.h)!=pid||
				GetProcessIdOfThread(thread.h)!=pid||WaitForSingleObject(process.h,0)!=WAIT_TIMEOUT)return false;
		BOOL in_job=FALSE;
		uint64_t current_birth=0;
		std::wstring mapped;
		return IsProcessInJob(process.h,job.h,&in_job)&&in_job&&
				probation_birth(process.h,current_birth)&&current_birth==birth&&
				probation_path(process.h,mapped)&&mapped==resources->generation_path+LR"(\AuroraFox.exe)"&&
				OrdinaryRootRecovery::committed_resources_live(*resources)&&
				WaitForSingleObject(process.h,0)==WAIT_TIMEOUT;
	}
	bool create_suspended_once() {
		if(!resources||!OrdinaryRootRecovery::committed_resources_live(*resources))return false;
		const auto &generation=resources->generation_path;
		if(generation.rfind(LR"(\\?\)",0)!=0)return false;
		const auto cwd=generation.substr(4), executable=cwd+LR"(\AuroraFox.exe)";
		if(!local_dos_path(cwd)||!local_dos_path(executable))return false;
		std::wstring environment;
		if(!normal_environment(environment))return false;
		Pin input,output;
		if(!DuplicateHandle(GetCurrentProcess(),child_input.h,GetCurrentProcess(),&input.h,0,TRUE,DUPLICATE_SAME_ACCESS))return false;
		SECURITY_ATTRIBUTES inheritable{sizeof(SECURITY_ATTRIBUTES),nullptr,TRUE};
		output.h=CreateFileW(L"NUL",GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,&inheritable,OPEN_EXISTING,0,nullptr);
		DWORD i=0,o=0;
		if(output.h==INVALID_HANDLE_VALUE||GetFileType(output.h)!=FILE_TYPE_CHAR||
				!GetHandleInformation(input.h,&i)||!(i&HANDLE_FLAG_INHERIT)||
				!GetHandleInformation(output.h,&o)||!(o&HANDLE_FLAG_INHERIT))return false;
		SIZE_T bytes=0;
		InitializeProcThreadAttributeList(nullptr,2,0,&bytes);
		if(!bytes||bytes>65536)return false;
		std::vector<ULONG_PTR> buffer((bytes+sizeof(ULONG_PTR)-1)/sizeof(ULONG_PTR));
		auto *attributes=reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer.data());
		if(!InitializeProcThreadAttributeList(attributes,2,0,&bytes))return false;
		struct AttrGuard {LPPROC_THREAD_ATTRIBUTE_LIST p; ~AttrGuard(){DeleteProcThreadAttributeList(p);}} guard{attributes};
		std::array<HANDLE,2> inherit={input.h,output.h};
		constexpr DWORD_PTR job_list=0x0002000du; // PROC_THREAD_ATTRIBUTE_JOB_LIST.
		if(!UpdateProcThreadAttribute(attributes,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,inherit.data(),sizeof(inherit),nullptr,nullptr)||
				!UpdateProcThreadAttribute(attributes,0,job_list,&job.h,sizeof(job.h),nullptr,nullptr))return false;
		std::wstring command=L"\""+executable+L"\""; // No fixture flags, shell, or CLI authority.
		STARTUPINFOEXW si{};si.StartupInfo.cb=sizeof(si);si.StartupInfo.dwFlags=STARTF_USESTDHANDLES;
		si.StartupInfo.hStdInput=input.h;si.StartupInfo.hStdOutput=output.h;
		si.StartupInfo.hStdError=output.h;si.lpAttributeList=attributes;
		PROCESS_INFORMATION created{};
		if(!OrdinaryRootRecovery::committed_resources_live(*resources)||
				!CreateProcessW(executable.c_str(),command.data(),nullptr,nullptr,TRUE,
						CREATE_SUSPENDED|EXTENDED_STARTUPINFO_PRESENT|CREATE_NO_WINDOW|CREATE_UNICODE_ENVIRONMENT,
						environment.data(),cwd.c_str(),&si.StartupInfo,&created))return false;
		process.h=created.hProcess;thread.h=created.hThread;pid=created.dwProcessId;
		if(!probation_birth(process.h,birth)||!exact_owned_candidate_live())return false;
		if(!DuplicateHandle(GetCurrentProcess(),resources->lease.h,process.h,&child_lease,0,FALSE,DUPLICATE_SAME_ACCESS)||
				!child_lease||!exact_owned_candidate_live())return false;
		const auto slot=reinterpret_cast<ULONG_PTR>(child_lease);
		// Exact existing phase-3 challenge layout accepts this bounded slot.
		return slot<=0x7ffffffcu&&(slot&3u)==0;
	}
	// Internal future caller must own ResumeThread and coordinate the
	// reciprocal child ACK. Never start, resume, or activate from here.
	bool exchange_phase3_once_after_resume() {
		if(exchange_attempted)return false;
		exchange_attempted=true;
		const uint64_t deadline=GetTickCount64()+35000;
		if(!exact_owned_candidate_live()||!exact_phase3_expected())return false;
		const auto caller_live=[&](){
			uint64_t current=0; BOOL in_job=FALSE;
			return GetTickCount64()<deadline&&GetProcessId(process.h)==pid&&
				WaitForSingleObject(process.h,0)==WAIT_TIMEOUT&&IsProcessInJob(process.h,job.h,&in_job)&&in_job&&
				probation_birth(process.h,current)&&current==birth;
		};
		const auto peer_live=[&](){
			ULONG actual=0;
			return caller_live()&&GetNamedPipeClientProcessId(reply.h,&actual)&&actual==pid;
		};
		for(;;) {
			if(!caller_live())return false;
			ULONG actual=0;
			if(GetNamedPipeClientProcessId(reply.h,&actual)) {
				if(actual!=pid)return false;
				break;
			}
			if(!ConnectNamedPipe(reply.h,nullptr)) {
				const DWORD why=GetLastError();
				if(why!=ERROR_PIPE_CONNECTED&&why!=ERROR_PIPE_LISTENING)return false;
			}
			Sleep(1);
		}
		DWORD mode=0;
		if(!GetNamedPipeHandleStateW(reply.h,&mode,nullptr,nullptr,nullptr,nullptr,0)||
				!(mode&PIPE_NOWAIT)||(mode&PIPE_READMODE_MESSAGE))return false;
		const auto copy=[&](const uint8_t *input,uint8_t *output,std::size_t n) {
			for(std::size_t at=0;at<n;) {
				if(!peer_live())return false;
				DWORD took=0,amount=DWORD(std::min<std::size_t>(n-at,4096));
				const BOOL ok=input?WriteFile(reply.h,input+at,amount,&took,nullptr):
					ReadFile(reply.h,output+at,amount,&took,nullptr);
				if(!ok&&(GetLastError()!=ERROR_NO_DATA||took))return false;
				if(took>amount)return false;
				at+=took;
				if(!took)Sleep(1);
			}
			return peer_live();
		};
		if(!copy(phase3_challenge.data(),nullptr,phase3_challenge.size()))return false;
		for(const auto &doc:resources->exact_signed_documents)
			if(!copy(doc.ptr(),nullptr,doc.size()))return false;
		trenvoq_ordinary_main_accept::Wire receipt{},ack{};
		DWORD trailing=0;
		trenvoq_ordinary_main_accept::ParentSequence sequence;
		if(!copy(nullptr,receipt.data(),receipt.size())||
				!PeekNamedPipe(reply.h,nullptr,0,nullptr,&trailing,nullptr)||trailing||
				!exact_owned_candidate_live()||!peer_live()||
				!sequence.accept_health(phase3_expected,receipt.data(),receipt.size(),ack)||
				!copy(ack.data(),nullptr,ack.size())||!exact_owned_candidate_live()||!peer_live())return false;
		return sequence.ack_written();
	}

	bool exact_phase3_expected() {
		using namespace trenvoq_ordinary_probation;
		if(!resources||resources->next_slot.size()!=Leaf{}.size()||!child_lease)return false;
		const auto &docs=resources->exact_signed_documents;
		const std::array<int64_t,3> maxima={8*1024*1024,8*1024*1024,16384};
		std::array<uint32_t,3> lens{};
		for(unsigned i=0;i<lens.size();++i) {
			const int64_t n=docs[i*2].size();
			if(n<2||n>maxima[i]||docs[i*2+1].size()!=512)return false;
			lens[i]=uint32_t(n);
		}
		uint64_t owner_birth=0;
		if(!probation_birth(GetCurrentProcess(),owner_birth))return false;
		const auto owner=GetCurrentProcessId();
		Nonce nonce{};
		Leaf leaf{};
		std::memcpy(nonce.data(),locator.data()+4,nonce.size());
		std::memcpy(leaf.data(),resources->next_slot.data(),leaf.size());
		const auto slot=uint64_t(reinterpret_cast<ULONG_PTR>(child_lease));
		return main_challenge(nonce,{owner,owner_birth},{pid,birth},leaf,lens,3,slot,phase3_challenge)&&
			trenvoq_ordinary_main_accept::Expected::from_phase3(phase3_expected,phase3_challenge,locator,
				owner,owner_birth,pid,birth,resources->next_slot,resources->next_manifest,
				resources->committed_image_sha,length(resources->exact_files[0]));
	}

	// Internal only. Product Boot cannot call this while the independent
	// startup gate is closed. No result here conveys startup authority.
	enum class Supervision { rejected, exited_zero, exited_nonzero };
	static Supervision supervise_current_root_once() {
		auto owned=prepare_from_current_root();
		if(!owned)return Supervision::rejected;
		return owned->resume_and_supervise_once();
		// Local RAII owner always closes the Job before releasing the lease.
	}
	Supervision resume_and_supervise_once() {
		if(resume_attempted)return Supervision::rejected;
		resume_attempted=true;
		if(!exact_owned_candidate_live()||!exact_phase3_expected()||!exact_owned_candidate_live()||
				ResumeThread(thread.h)!=1||!exact_owned_candidate_live()||
				!exchange_phase3_once_after_resume()||!exact_owned_candidate_live())return Supervision::rejected;
		// The Main handshake deadline bounds launch, not this owner's
		// custody. Child-side profile/Core admission policy is unchanged.
		const auto exited=[&](){
			DWORD code=1;
			if(!GetExitCodeProcess(process.h,&code))return Supervision::rejected;
			return code==0?Supervision::exited_zero:Supervision::exited_nonzero;
		};
		for(;;) {
			const auto waited=WaitForSingleObject(process.h,1000);
			if(waited==WAIT_OBJECT_0)return exited();
			if(waited!=WAIT_TIMEOUT)return Supervision::rejected;
			if(!exact_owned_candidate_live()||
					!PeekNamedPipe(reply.h,nullptr,0,nullptr,nullptr,nullptr)||
					!ordinary_owned_main_peer_live(process.h,job.h,reply.h,pid,creation_time())) {
				// Process may have exited between a timeout and the probe.
				return WaitForSingleObject(process.h,0)==WAIT_OBJECT_0?exited():Supervision::rejected;
			}
		}
	}
	FILETIME creation_time() const {
		FILETIME value{};
		value.dwLowDateTime=DWORD(birth);
		value.dwHighDateTime=DWORD(birth>>32u);
		return value;
	}

public:
	~OrdinaryCommittedRestartSupervisor() {
		if(job.h!=INVALID_HANDLE_VALUE){CloseHandle(job.h);job.h=INVALID_HANDLE_VALUE;}
		if(process.h!=INVALID_HANDLE_VALUE&&WaitForSingleObject(process.h,0)==WAIT_TIMEOUT) {
			TerminateProcess(process.h,1);
			WaitForSingleObject(process.h,2000);
		}
	}
	OrdinaryCommittedRestartSupervisor(const OrdinaryCommittedRestartSupervisor&)=delete;
	OrdinaryCommittedRestartSupervisor& operator=(const OrdinaryCommittedRestartSupervisor&)=delete;
	static std::unique_ptr<OrdinaryCommittedRestartSupervisor> prepare_from_current_root() {
		auto selection=OrdinaryRootRecovery::read_first_committed_root();
		if(!selection||!selection->exact_committed_resources_live())return {};
		auto supervisor=std::unique_ptr<OrdinaryCommittedRestartSupervisor>(new(std::nothrow) OrdinaryCommittedRestartSupervisor);
		if(!supervisor||!supervisor->prepare_private_channels())return {};
		supervisor->resources=selection->take_committed_resources();
		if(!supervisor->resources||!supervisor->create_suspended_once())return {};
		return supervisor;
	}
};
