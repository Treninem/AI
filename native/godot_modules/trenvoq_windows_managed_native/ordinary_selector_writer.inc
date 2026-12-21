// Included in the Windows native TU after pinned file/ACL helpers.
// This deliberately has no invocation until the independent normal selector
// reader and genuine committed Main receipt exist. It never uses the review
// pointer, legacy journal, arbitrary paths or a user-supplied commit flag.
namespace {
enum class FirstSelectorPublication { refused, verified, uncertain };
class FirstOrdinarySelectorWriter {
	using Record=trenvoq_ordinary_selector::Record;
	using Phase=trenvoq_ordinary_selector::Phase;
	using NtOpen=NTSTATUS (NTAPI *)(PHANDLE,ACCESS_MASK,POBJECT_ATTRIBUTES,PIO_STATUS_BLOCK,
			PLARGE_INTEGER,ULONG,ULONG,ULONG,ULONG,PVOID,ULONG);
	using NtSet=NTSTATUS (NTAPI *)(HANDLE,PIO_STATUS_BLOCK,PVOID,ULONG,FILE_INFORMATION_CLASS);
	using NtQuery=NTSTATUS (NTAPI *)(HANDLE,PIO_STATUS_BLOCK,PVOID,ULONG,FILE_INFORMATION_CLASS);
	static constexpr std::wstring_view active=L"active";
	static constexpr ULONG not_found=0xc0000034u,sharing=0xc0000043u;
	static constexpr ULONG delete_access=0x00010000u;
	const Pin &workspace,&lease;
	const std::wstring root;
	const BY_HANDLE_FILE_INFORMATION root_id,lease_id;
	const NtOpen open_nt;
	const NtSet set_nt;
	const NtQuery query_nt;
	struct Snapshot {
		Pin handle;
		BY_HANDLE_FILE_INFORMATION info{};
		std::string record;
		bool absent=false;
	};

	NTSTATUS open_at(const Pin &anchor,Pin &out,std::wstring_view name,ACCESS_MASK rights,ULONG sharing_mode,ULONG disposition,
			PSECURITY_DESCRIPTOR sd=nullptr,bool directory=false) const {
		if(!open_nt||name.empty()||name.size()>64||name.find_first_of(L"/\\:")!=std::wstring_view::npos||
				name.find(wchar_t{})!=std::wstring_view::npos)return static_cast<NTSTATUS>(0xc000000du);
		UNICODE_STRING str{};
		str.Buffer=const_cast<PWSTR>(name.data());str.Length=USHORT(name.size()*sizeof(wchar_t));str.MaximumLength=str.Length;
		OBJECT_ATTRIBUTES attrs{};
		attrs.Length=sizeof(attrs);attrs.RootDirectory=anchor.h;attrs.ObjectName=&str;attrs.SecurityDescriptor=sd;
		IO_STATUS_BLOCK io{};
		HANDLE got=INVALID_HANDLE_VALUE;
		const ULONG options=directory?(disposition==2u?0x00200021u:0x00200020u):
				(0x00200060u|(disposition==2u?2u:0u));
		const auto status=open_nt(&got,rights,&attrs,&io,nullptr,FILE_ATTRIBUTE_NORMAL,sharing_mode,disposition,
				options,nullptr,0); // FILE_OPEN_REPARSE_POINT, synchronous; file create uses WRITE_THROUGH
		if(got&&got!=INVALID_HANDLE_VALUE)out.h=got;
		if(status==0&&(out.h==INVALID_HANDLE_VALUE||io.Information!=(disposition==2u?2u:1u)))
			return static_cast<NTSTATUS>(0xc000000du);
		return status;
	}

	NTSTATUS open_relative(Pin &out,std::wstring_view name,ACCESS_MASK rights,ULONG sharing_mode,ULONG disposition,
			PSECURITY_DESCRIPTOR sd=nullptr) const {
		return open_at(workspace,out,name,rights,sharing_mode,disposition,sd);
	}

	bool owner_still_holds() const {
		BY_HANDLE_FILE_INFORMATION wr{},ls{};
		if(!set_nt||!identify(workspace,root,true,wr)||!same_file(root_id,wr)||
				!ordinary_case(workspace)||!private_owner_acl(workspace,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)||
				!identify(lease,root+L"\\owner.lease",false,ls)||ls.dwVolumeSerialNumber!=wr.dwVolumeSerialNumber||
				!same_file(lease_id,ls)||CompareFileTime(&lease_id.ftCreationTime,&ls.ftCreationTime)!=0||
				!only_default_stream(lease)||!private_owner_acl(lease,0))return false;
		ULONG granted=0;IO_STATUS_BLOCK result{};
		constexpr ULONG custody=FILE_READ_DATA|FILE_WRITE_DATA|READ_CONTROL|SYNCHRONIZE;
		if(!query_nt||query_nt(lease.h,&result,&granted,sizeof(granted),static_cast<FILE_INFORMATION_CLASS>(8))!=0||
				result.Information!=sizeof(granted)||(granted&custody)!=custody)return false;
		for(ULONG data:{ULONG(FILE_READ_DATA),ULONG(FILE_WRITE_DATA)}) {
			Pin probe;
			if(static_cast<ULONG>(open_relative(probe,L"owner.lease",data|SYNCHRONIZE,
					FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,1))!=sharing||
					probe.h!=INVALID_HANDLE_VALUE)return false;
		}
		return true;
	}

	bool read_active(Snapshot &s,bool rollback=false) const {
		const ULONG access=FILE_GENERIC_READ|(rollback?delete_access:0u);
		const auto status=static_cast<ULONG>(open_relative(s.handle,active,access,
				FILE_SHARE_READ|FILE_SHARE_DELETE,1));
		if(status==not_found&&s.handle.h==INVALID_HANDLE_VALUE){s.absent=true;return true;}
		if(status!=0||!identify(s.handle,root+L"\\active",false,s.info)||
				s.info.dwVolumeSerialNumber!=root_id.dwVolumeSerialNumber||s.info.nNumberOfLinks!=1||
				!private_owner_acl(s.handle,0)||!only_default_stream(s.handle)||
				length(s.info)<1||length(s.info)>trenvoq_ordinary_selector::limit)return false;
		s.record.resize(std::size_t(length(s.info)));
		DWORD got=0;
		if(!ReadFile(s.handle.h,s.record.data(),DWORD(s.record.size()),&got,nullptr)||got!=s.record.size())return false;
		uint8_t extra=0;
		BY_HANDLE_FILE_INFORMATION again{};
		Record parsed{};
		return ReadFile(s.handle.h,&extra,1,&got,nullptr)&&got==0&&GetFileInformationByHandle(s.handle.h,&again)&&
				same_file(s.info,again)&&length(s.info)==length(again)&&
				trenvoq_ordinary_selector::decode(s.record,parsed);
	}

	static bool same_snapshot(const Snapshot &a,const Snapshot &b) {
		if(a.absent||b.absent)return a.absent&&b.absent;
		return a.record==b.record&&same_file(a.info,b.info)&&CompareFileTime(&a.info.ftCreationTime,&b.info.ftCreationTime)==0;
	}

	static PSECURITY_DESCRIPTOR selector_security(bool directory=false) {
		Pin token;
		if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token.h))return nullptr;
		alignas(TOKEN_USER) unsigned char memory[4096]{};
		DWORD bytes=0;
		if(!GetTokenInformation(token.h,TokenUser,memory,sizeof(memory),&bytes))return nullptr;
		wchar_t *sid=nullptr;
		if(!ConvertSidToStringSidW(reinterpret_cast<const TOKEN_USER *>(memory)->User.Sid,&sid))return nullptr;
		const auto sid_cleanup=std::unique_ptr<wchar_t,decltype(&LocalFree)>(sid,LocalFree);
		std::wstring rule=L"O:";rule+=sid;
		rule+=directory?L"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;":L"D:P(A;;FA;;;SY)(A;;FA;;;";
		rule+=sid;rule+=L")";
		PSECURITY_DESCRIPTOR descriptor=nullptr;
		return ConvertStringSecurityDescriptorToSecurityDescriptorW(rule.c_str(),SDDL_REVISION_1,&descriptor,nullptr)?descriptor:nullptr;
	}

	static bool mark_delete(const Pin &file) {
		FILE_DISPOSITION_INFO remove{};
		remove.DeleteFile=TRUE;
		return SetFileInformationByHandle(file.h,FileDispositionInfo,&remove,sizeof(remove));
	}

	bool reveal(Pin &source,std::wstring_view basename,bool replace) const {
		// Same-directory source-handle rename, constant basename. No path
		// fallback. Exact published root/lease remain pinned before each CAS.
		if(basename!=active&&(basename.size()!=64||basename.find_first_not_of(L"0123456789abcdef")!=std::wstring_view::npos))
			return false;
		struct Rename {BOOLEAN replace;HANDLE root;ULONG bytes;WCHAR name[64];} request{};
		request.replace=replace?TRUE:FALSE;
		request.bytes=ULONG(basename.size()*sizeof(wchar_t));
		std::memcpy(request.name,basename.data(),request.bytes);
		IO_STATUS_BLOCK io{};
		return set_nt(source.h,&io,&request,ULONG(offsetof(Rename,name)+request.bytes),
				static_cast<FILE_INFORMATION_CLASS>(10))==0;
	}

	FirstSelectorPublication replace_exact(const Snapshot &prior,const Record &next) const {
		const auto bytes=trenvoq_ordinary_selector::encode(next);
		if(bytes.empty()||!owner_still_holds())return FirstSelectorPublication::refused;
		Ref<Crypto> crypto=Crypto::create();
		if(crypto.is_null())return FirstSelectorPublication::refused;
		const auto nonce=crypto->generate_random_bytes(16);
		if(nonce.size()!=16)return FirstSelectorPublication::refused;
		const auto token=String::hex_encode_buffer(nonce.ptr(),nonce.size()).ascii();
		std::wstring leaf=L"selector-tmp-";
		for(int i=0;i<token.length();++i)leaf+=wchar_t(token[i]);
		const auto security=std::unique_ptr<void,decltype(&LocalFree)>(selector_security(),LocalFree);
		Pin staged;
		if(!security||open_relative(staged,leaf,FILE_GENERIC_READ|FILE_GENERIC_WRITE|delete_access,
				FILE_SHARE_READ,2,security.get())!=0)return FirstSelectorPublication::refused;
		struct RemoveOnlyUnpublished { const Pin &h; bool revealed=false;
			~RemoveOnlyUnpublished(){if(!revealed)FirstOrdinarySelectorWriter::mark_delete(h);}
		} cleanup{staged};
		DWORD written=0;
		BY_HANDLE_FILE_INFORMATION staged_id{};
		Snapshot compare;
		if(!identify(staged,root+L"\\"+leaf,false,staged_id)||staged_id.nNumberOfLinks!=1||
				staged_id.dwVolumeSerialNumber!=root_id.dwVolumeSerialNumber||!private_owner_acl(staged,0)||
				!only_default_stream(staged)||!WriteFile(staged.h,bytes.data(),DWORD(bytes.size()),&written,nullptr)||
				written!=bytes.size()||!FlushFileBuffers(staged.h)||!owner_still_holds()||
				!read_active(compare)||!same_snapshot(prior,compare)||!reveal(staged,active,!prior.absent))return FirstSelectorPublication::refused;
		cleanup.revealed=true; // Never delete a possibly published selector on an uncertain readback.
		if(!FlushFileBuffers(staged.h))return FirstSelectorPublication::uncertain;
		CloseHandle(staged.h);staged.h=INVALID_HANDLE_VALUE;
		Snapshot confirmed;
		return read_active(confirmed)&&!confirmed.absent&&same_file(staged_id,confirmed.info)&&
				confirmed.record==bytes&&owner_still_holds()?FirstSelectorPublication::verified:FirstSelectorPublication::uncertain;
	}

	bool private_catalog_dir(const Pin &dir,const std::wstring &name,BY_HANDLE_FILE_INFORMATION &id) const {
		return identify(dir,name,true,id)&&id.dwVolumeSerialNumber==root_id.dwVolumeSerialNumber&&ordinary_case(dir)&&
				private_owner_acl(dir,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE);
	}
	bool catalog_entry(const Pin &catalog,const std::wstring &base,std::wstring_view name,const PackedByteArray &exact) const {
		Pin item;
		if(open_at(catalog,item,name,FILE_GENERIC_READ,FILE_SHARE_READ,1)!=0)return false;
		BY_HANDLE_FILE_INFORMATION before{},after{};
		if(!identify(item,base+L"\\"+std::wstring(name),false,before)||before.dwVolumeSerialNumber!=root_id.dwVolumeSerialNumber||
				before.nNumberOfLinks!=1||length(before)!=uint64_t(exact.size())||!private_owner_acl(item,0)||!only_default_stream(item))return false;
		std::array<uint8_t,4096> buf{};
		const auto size=std::size_t(exact.size());
		for(std::size_t pos=0;pos<size;) {
			const auto want=DWORD(std::min(buf.size(),size-pos));
			DWORD got=0;
			if(!ReadFile(item.h,buf.data(),want,&got,nullptr)||got!=want||
					std::memcmp(buf.data(),exact.ptr()+pos,got))return false;
			pos+=got;
		}
		DWORD got=0;
		return ReadFile(item.h,buf.data(),1,&got,nullptr)&&got==0&&GetFileInformationByHandle(item.h,&after)&&
				same_file(before,after)&&length(before)==length(after)&&
				CompareFileTime(&before.ftLastWriteTime,&after.ftLastWriteTime)==0;
	}
	bool sealed_catalog(const Pin &catalog,const std::wstring &base,const std::array<PackedByteArray,6> &exact) const {
		const auto &names=trenvoq_ordinary_selector::catalog_leaves;
		for(unsigned i=0;i<names.size();++i) if(!catalog_entry(catalog,base,names[i],exact[i]))return false;
		WIN32_FIND_DATAW entry{};
		const auto listing=FindFirstFileW((base+L"\\*").c_str(),&entry);
		if(listing==INVALID_HANDLE_VALUE)return false;
		unsigned count=0;bool correct=true;
		do {
			const std::wstring_view name(entry.cFileName);
			if(name==L"."||name==L"..")continue;
			if((entry.dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY))||
					std::find(names.begin(),names.end(),name)==names.end()||++count>names.size()){correct=false;break;}
		}while(FindNextFileW(listing,&entry));
		const auto status=GetLastError();FindClose(listing);
		return correct&&status==ERROR_NO_MORE_FILES&&count==names.size()&&owner_still_holds();
	}

public:
	// This constructor carries already pinned private workspace and original
	// exclusive custody, not trust in a filename supplied by an outside caller.
	FirstOrdinarySelectorWriter(const Pin &w,const Pin &l,const std::wstring &canonical,
			const BY_HANDLE_FILE_INFORMATION &directory,const BY_HANDLE_FILE_INFORMATION &writer):
			workspace(w),lease(l),root(canonical),root_id(directory),lease_id(writer),
			open_nt(reinterpret_cast<NtOpen>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"),"NtCreateFile"))),
			set_nt(reinterpret_cast<NtSet>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"),"NtSetInformationFile"))),
			query_nt(reinterpret_cast<NtQuery>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"),"NtQueryInformationFile"))) {}

	// Defensive persistence before any active-selector mutation. Supply
	// only the same six immutable native-approved snapshots; no filename
	// or output directory input. Unpublished partial temp is never read.
	bool persist_catalog(const Record &identity,const std::array<PackedByteArray,6> &exact,
			const owner_inventory::ApprovedOrdinaryTarget &approved) const {
		using namespace trenvoq_ordinary_selector;
		if(!valid(identity)||!approved.valid()||approved.manifest!=digest_hex(identity.next)||!owner_still_holds())return false;
		for(unsigned i=0;i<exact.size();i+=2) {
			const auto max=i==4?16384:8*1024*1024;
			if(exact[i].size()<2||exact[i].size()>max||exact[i+1].size()!=512||
					!trenvoq_release_trust::verify_detached_signature(exact[i],exact[i+1]))return false;
		}
		if(!matches_hex(bytes_sha256(exact[0].ptr(),exact[0].size()),digest_hex(identity.previous))||
				!matches_hex(bytes_sha256(exact[2].ptr(),exact[2].size()),approved.manifest))return false;
		DetachedDispatcherDescriptor role;
		if(!DescriptorReader(std::string_view(reinterpret_cast<const char *>(exact[4].ptr()),exact[4].size()))
				.read(role,DescriptorPurpose::retained_cache)||role.manifest_sha256!=approved.manifest||
				role.target_version!=approved.version)return false;
		constexpr ULONG dir_access=0x001200A7u,share=FILE_SHARE_READ|FILE_SHARE_WRITE;
		const auto dir_sd=std::unique_ptr<void,decltype(&LocalFree)>(selector_security(true),LocalFree);
		const auto file_sd=std::unique_ptr<void,decltype(&LocalFree)>(selector_security(),LocalFree);
		Pin metadata;
		if(!dir_sd||!file_sd)return false;
		ULONG status=static_cast<ULONG>(open_at(workspace,metadata,metadata_leaf,dir_access,share,1,nullptr,true));
		if(status==not_found&&metadata.h==INVALID_HANDLE_VALUE)
			status=static_cast<ULONG>(open_at(workspace,metadata,metadata_leaf,dir_access,share,2,dir_sd.get(),true));
		const auto location=root+L"\\"+std::wstring(metadata_leaf);
		BY_HANDLE_FILE_INFORMATION metadata_id{},existing{};
		if(status!=0||!private_catalog_dir(metadata,location,metadata_id))return false;
		const auto sha=digest_hex(identity.next);
		const std::wstring canonical(sha.begin(),sha.end());
		Pin found;
		status=static_cast<ULONG>(open_at(metadata,found,canonical,dir_access,share,1,nullptr,true));
		if(status==0) return private_catalog_dir(found,location+L"\\"+canonical,existing)&&
				sealed_catalog(found,location+L"\\"+canonical,exact);
		if(status!=not_found||found.h!=INVALID_HANDLE_VALUE)return false;
		Ref<Crypto> crypto=Crypto::create();
		if(crypto.is_null())return false;
		const auto rng=crypto->generate_random_bytes(16);
		if(rng.size()!=16)return false;
		const auto entropy=String::hex_encode_buffer(rng.ptr(),rng.size()).ascii();
		std::wstring staging=L"catalog-tmp-";
		for(int i=0;i<entropy.length();++i)staging+=wchar_t(entropy[i]);
		Pin temp;
		BY_HANDLE_FILE_INFORMATION before{},after{};
		const auto temporary_path=location+L"\\"+staging;
		if(open_at(metadata,temp,staging,dir_access|delete_access,share,2,dir_sd.get(),true)!=0||
				!private_catalog_dir(temp,temporary_path,before))return false;
		for(unsigned i=0;i<catalog_leaves.size();++i) {
			const auto leaf=catalog_leaves[i];
			const auto &contents=exact[i];
			Pin leaf_pin;
			DWORD written=0;
			BY_HANDLE_FILE_INFORMATION id{};
			if(open_at(temp,leaf_pin,leaf,FILE_GENERIC_READ|FILE_GENERIC_WRITE,FILE_SHARE_READ,2,file_sd.get())!=0||
					!identify(leaf_pin,temporary_path+L"\\"+std::wstring(leaf),false,id)||id.nNumberOfLinks!=1||
					id.dwVolumeSerialNumber!=root_id.dwVolumeSerialNumber||!private_owner_acl(leaf_pin,0)||
					!only_default_stream(leaf_pin)||!WriteFile(leaf_pin.h,contents.ptr(),DWORD(contents.size()),&written,nullptr)||
					written!=contents.size()||!FlushFileBuffers(leaf_pin.h))return false;
		}
		if(!sealed_catalog(temp,temporary_path,exact)||!private_catalog_dir(metadata,location,after)||
				!same_file(metadata_id,after)||!reveal(temp,canonical,false))return false;
		const auto anchored=location+L"\\"+canonical;
		return private_catalog_dir(temp,anchored,after)&&same_file(before,after)&&sealed_catalog(temp,anchored,exact);
	}
	// Before wiring: normal loader verifies catalog+prior independently and
	// this is called only with the actual retained live probation proof.
	FirstSelectorPublication begin_first_trial(const Record &trial) const {
		Snapshot prior;
		if(trial.phase!=Phase::trial||!owner_still_holds()||!read_active(prior)||!prior.absent)return FirstSelectorPublication::refused;
		return replace_exact(prior,trial);
	}
	// Must be invoked only by the real committed launcher after exact Main
	// health, not the inert channel. The previous known root remains pinned.
	FirstSelectorPublication promote_first_trial_after_main(const Record &verified_trial) const {
		Snapshot old;
		if(verified_trial.phase!=Phase::trial||!owner_still_holds()||!read_active(old)||
				old.absent||old.record!=trenvoq_ordinary_selector::encode(verified_trial))return FirstSelectorPublication::refused;
		Record next=verified_trial; next.phase=Phase::known_good;
		return replace_exact(old,next);
	}
	// First activation's independently verified previous state is absence.
	// Refuse any wrong/known-good/foreign/replaced file; delete only held trial.
	static trenvoq_ordinary_selector::RecoveryFileStamp recovery_stamp(const BY_HANDLE_FILE_INFORMATION &a) {
		const auto u=[](const FILETIME &time){return (uint64_t(time.dwHighDateTime)<<32)|time.dwLowDateTime;};
		return {a.dwVolumeSerialNumber,a.nFileIndexHigh,a.nFileIndexLow,u(a.ftCreationTime),u(a.ftLastWriteTime),length(a)};
	}

	bool restore_first_root(const Record &trial,const BY_HANDLE_FILE_INFORMATION *observed=nullptr) const {
		Snapshot old,recheck;
		if(trial.phase!=Phase::trial||!owner_still_holds()||!read_active(old,true)||old.absent||
				old.record!=trenvoq_ordinary_selector::encode(trial)||!read_active(recheck,true)||
				!same_snapshot(old,recheck)||(observed&&!trenvoq_ordinary_selector::matches_interrupted_first_trial(
						trial,recovery_stamp(*observed),recheck.record,recovery_stamp(recheck.info)))||
				!owner_still_holds()||!mark_delete(old.handle))return false;
		CloseHandle(old.handle.h);old.handle.h=INVALID_HANDLE_VALUE;
		CloseHandle(recheck.handle.h);recheck.handle.h=INVALID_HANDLE_VALUE;
		Snapshot restored;
		return read_active(restored)&&restored.absent&&owner_still_holds();
	}
};
} // namespace
