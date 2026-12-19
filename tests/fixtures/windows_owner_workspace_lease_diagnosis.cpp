// Disposable NTFS parity probe for the owner workspace link, not the application.
// No Godot build, secrets, application startup, or product paths.
#include "fixture_materializer_io.h"
#include "owner_preparation_name_at_review.h"
#include <bcrypt.h>
#include <aclapi.h>
#include <sddl.h>
#include <array>
#include <cwchar>
#include <memory>
#include <string>

using namespace trenvoq_fixture_materializer_io;

struct Pin {
	HANDLE h=INVALID_HANDLE_VALUE;
	Pin()=default;
	Pin(const Pin &)=delete;
	Pin &operator=(const Pin &)=delete;
	~Pin() { if (h!=INVALID_HANDLE_VALUE) CloseHandle(h); }
};

static bool read_identity(HANDLE h,const std::wstring &expected,bool directory,BY_HANDLE_FILE_INFORMATION &info) {
	std::array<wchar_t,1600> name{};
	const auto n=GetFinalPathNameByHandleW(h,name.data(),DWORD(name.size()),FILE_NAME_NORMALIZED|VOLUME_NAME_DOS);
	return n!=0 && n<name.size() && expected==std::wstring(name.data(),n) &&
			GetFileType(h)==FILE_TYPE_DISK && GetFileInformationByHandle(h,&info) &&
			!(info.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT) &&
			((info.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0)==directory &&
			(directory || info.nNumberOfLinks==1);
}

bool ordinary_case(const Pin &p) {
	using Query = NTSTATUS (NTAPI *)(HANDLE, PIO_STATUS_BLOCK, void *, ULONG, FILE_INFORMATION_CLASS);
	HMODULE mod = GetModuleHandleW(L"ntdll.dll");
	if (!mod) return false;
	const auto query = reinterpret_cast<Query>(GetProcAddress(mod, "NtQueryInformationFile"));
	IO_STATUS_BLOCK status{};
	ULONG flags = 0;
	return query && query(p.h, &status, &flags, sizeof(flags), static_cast<FILE_INFORMATION_CLASS>(71)) == 0 &&
			status.Information == sizeof(flags) && flags == 0;
}

static bool same_id(const BY_HANDLE_FILE_INFORMATION &a,const BY_HANDLE_FILE_INFORMATION &b) {
	return a.dwVolumeSerialNumber==b.dwVolumeSerialNumber &&
			a.nFileIndexHigh==b.nFileIndexHigh && a.nFileIndexLow==b.nFileIndexLow;
}

bool private_owner_acl(const Pin &p) {
	HANDLE raw_token=nullptr;
	if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &raw_token) || !raw_token) return false;
	Pin process_token;
	process_token.h=raw_token;
	alignas(TOKEN_USER) unsigned char storage[4096]{};
	DWORD count = 0;
	if (!GetTokenInformation(process_token.h, TokenUser, storage, sizeof(storage), &count)) return false;
	const auto *user = reinterpret_cast<const TOKEN_USER *>(storage);
	alignas(void *) unsigned char system[SECURITY_MAX_SID_SIZE]{};
	count = sizeof(system);
	if (!CreateWellKnownSid(WinLocalSystemSid, nullptr, system, &count)) return false;
	PSID owner = nullptr;
	PACL acl = nullptr;
	PSECURITY_DESCRIPTOR descriptor = nullptr;
	const DWORD status = GetSecurityInfo(p.h, SE_FILE_OBJECT,
			OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION, &owner, nullptr, &acl, nullptr, &descriptor);
	const auto guard = std::unique_ptr<void, decltype(&LocalFree)>(descriptor, LocalFree);
	if (status != ERROR_SUCCESS || !descriptor) return false;
	SECURITY_DESCRIPTOR_CONTROL control{};
	DWORD revision = 0;
	if (!owner || !EqualSid(owner, user->User.Sid) || !acl || acl->AceCount != 2 ||
			!IsValidAcl(acl) || !GetSecurityDescriptorControl(descriptor, &control, &revision) ||
			!(control & SE_DACL_PROTECTED)) return false;
	bool found_user = false, found_system = false;
	for (DWORD i = 0; i < acl->AceCount; ++i) {
		void *entry = nullptr;
		if (!GetAce(acl, i, &entry) || !entry) return false;
		const auto *ace = static_cast<const ACCESS_ALLOWED_ACE *>(entry);
		if (ace->Header.AceType != ACCESS_ALLOWED_ACE_TYPE ||
				(ace->Header.AceFlags & ~(OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE)) != 0 ||
				ace->Mask != FILE_ALL_ACCESS) return false;
		const auto sid = const_cast<DWORD *>(&ace->SidStart);
		if (!IsValidSid(sid)) return false;
		if (EqualSid(sid, user->User.Sid) && !found_user) found_user = true;
		else if (EqualSid(sid, system) && !found_system) found_system = true;
		else return false;
	}
	return found_user && found_system;
}


static std::string digest_hex(const std::string &text) {
	BCRYPT_ALG_HANDLE alg=nullptr;
	BCRYPT_HASH_HANDLE hash=nullptr;
	std::array<UCHAR,32> bytes{};
	if (BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)!=0) return {};
	const bool ok=BCryptCreateHash(alg,&hash,nullptr,0,nullptr,0,0)==0 &&
			BCryptHashData(hash,reinterpret_cast<PUCHAR>(const_cast<char *>(text.data())),ULONG(text.size()),0)==0 &&
			BCryptFinishHash(hash,bytes.data(),ULONG(bytes.size()),0)==0;
	if(hash) BCryptDestroyHash(hash);
	BCryptCloseAlgorithmProvider(alg,0);
	if(!ok)return {};
	constexpr char hex[]="0123456789abcdef";
	std::string result;
	for(auto p:bytes){result+=hex[p>>4];result+=hex[p&15];}
	return result;
}

static bool exact_leaf(std::wstring_view value,std::wstring_view prefix,size_t hex_len) {
	if(value.size()!=prefix.size()+hex_len||value.substr(0,prefix.size())!=prefix)return false;
	for(wchar_t c:value.substr(prefix.size())) if(!((c>=L'0'&&c<=L'9')||(c>=L'a'&&c<=L'f')))return false;
	return true;
}
static bool checked_acl(const Pin &p,DWORD required_flags) {
	// Same two ACEs/owner as baseline, additionally require the precise flags.
	if (!private_owner_acl(p)) return false;
	PACL acl=nullptr;
	PSECURITY_DESCRIPTOR raw=nullptr;
	const DWORD status=GetSecurityInfo(p.h,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION,nullptr,nullptr,&acl,nullptr,&raw);
	const auto guard=std::unique_ptr<void,decltype(&LocalFree)>(raw,LocalFree);
	if(status!=ERROR_SUCCESS||!raw||!acl||acl->AceCount!=2)return false;
	for(DWORD i=0;i<2;++i){
		void *ace=nullptr;
		if(!GetAce(acl,i,&ace)||!ace||static_cast<const ACE_HEADER *>(ace)->AceFlags!=required_flags)return false;
	}
	return true;
}
static bool probe(NtCreate open,const Pin &peer,const std::wstring &workspace,const std::wstring &name,
		DWORD volume,unsigned variant,bool busy) {
	const auto leaf_open=[open](Pin &out,const Pin &parent,std::wstring_view leaf,bool dir,ULONG &status_out) {
		UNICODE_STRING string{};
		string.Buffer=const_cast<PWSTR>(leaf.data());
		string.Length=USHORT(leaf.size()*sizeof(wchar_t));
		string.MaximumLength=string.Length;
		OBJECT_ATTRIBUTES attrs{};
		attrs.Length=sizeof(attrs);
		attrs.RootDirectory=parent.h;
		attrs.ObjectName=&string;
		IO_STATUS_BLOCK io{};
		HANDLE got=INVALID_HANDLE_VALUE;
		// Exact application relative open. C# uses the same flags and share,
		// with OBJ_CASE_INSENSITIVE; app intentionally insists on exact name.
		const NTSTATUS status=open(&got,dir?0x001200A7u:0xc0120000u,&attrs,&io,
				nullptr,0,dir?3u:0u,1u,0x00200020u,nullptr,0);
		status_out=static_cast<ULONG>(status);
		if(got && got!=INVALID_HANDLE_VALUE)out.h=got;
		return status==0 && io.Information==1u && out.h!=INVALID_HANDLE_VALUE;
	};
	Pin ws,lease;
	ULONG status=0;
	BY_HANDLE_FILE_INFORMATION id{};
	unsigned stage=1;
	bool ok=leaf_open(ws,peer,name,true,status);
	if(ok){stage=2;ok=read_identity(ws.h,workspace,true,id);}
	if(ok){stage=3;ok=ordinary_case(ws);}
	if(ok){stage=4;ok=id.dwVolumeSerialNumber==volume;}
	if(ok){stage=5;ok=checked_acl(ws,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE);}
	if(ok){
		stage=6;
		const bool got=leaf_open(lease,ws,L"owner.lease",false,status);
		ok=busy?(!got && status==0xc0000043u):got;
	}
	if(ok && !busy){stage=7;ok=read_identity(lease.h,workspace+L"\\owner.lease",false,id) &&
			id.dwVolumeSerialNumber==volume && checked_acl(lease,0);}
	std::printf("TRENVOQ_OWNER_WORKSPACE_PHASE variant=%u stage=%u success=%u ntstatus=0x%08lx busy=%u\n",
			variant,stage,unsigned(ok),static_cast<unsigned long>(status),unsigned(busy));
	return ok;
}
int wmain(int argc,wchar_t **argv) {
	wchar_t ci[12]{}, raw[1024]{};
	const DWORD n=GetEnvironmentVariableW(L"RUNNER_TEMP",raw,1024);
	if(argc!=11||GetEnvironmentVariableW(L"GITHUB_ACTIONS",ci,12)!=4||std::wstring_view(ci)!=L"true"||
			n<4||n>=1024||raw[1]!=L':'||raw[2]!=L'\\'||
			!exact_leaf(argv[1],L"tq-owner-lease-diag-",32)||!exact_leaf(argv[2],L"tq-prep-",64)||
			(std::wstring_view(argv[3])!=L"busy"&&std::wstring_view(argv[3])!=L"released")||
			!exact_leaf(argv[4],L"",64)||!exact_leaf(argv[5],L"",64)||
			!exact_leaf(argv[6],L"",64)||!exact_leaf(argv[7],L"",64)||
			!exact_leaf(argv[8],L"",8)||!exact_leaf(argv[9],L"",8)||!exact_leaf(argv[10],L"",8))return 2;
	const std::wstring base=L"\\\\?\\"+std::wstring(raw,n)+L"\\"+argv[1];
	const std::wstring install=base+L"\\Programs\\AuroraFox", parent=base+L"\\TRENVOQ.ManagedUpdate";
	Pin root,peer,alternate;
	const auto hold=[](Pin &out,const std::wstring &path,DWORD access,DWORD share) {
		out.h=CreateFileW(path.c_str(),access,share,nullptr,OPEN_EXISTING,
				FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,nullptr);
	};
	hold(root,install,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ);
	hold(peer,parent,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE);
	BY_HANDLE_FILE_INFORMATION rid{},pid{};
	if(!read_identity(root.h,install,true,rid)||!read_identity(peer.h,parent,true,pid)||rid.dwVolumeSerialNumber!=pid.dwVolumeSerialNumber||
			!ordinary_case(peer)||!checked_acl(peer,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)){
		std::puts("TRENVOQ_OWNER_WORKSPACE_DIAGNOSTIC_REFUSED root_peer_identity_or_acl");
		return 3;
	}
	std::array<wchar_t,4096> path{};
	const DWORD count=GetFinalPathNameByHandleW(root.h,path.data(),DWORD(path.size()),FILE_NAME_NORMALIZED|VOLUME_NAME_GUID);
	if(!count||count>=path.size()){
		std::printf("TRENVOQ_OWNER_WORKSPACE_DIAGNOSTIC_REFUSED guid_win32=%lu\n",static_cast<unsigned long>(GetLastError()));
		return 4;
	}
	const std::wstring_view guid(path.data(),count);
	const bool exact_prefix=guid.substr(0,11)==L"\\\\?\\Volume{";
	const bool folded_prefix=guid.size()>=11 && CompareStringOrdinal(guid.data(),11,L"\\\\?\\Volume{",11,TRUE)==CSTR_EQUAL;
	int size=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,path.data(),int(count),nullptr,0,nullptr,nullptr);
	if(size<=0||size>4096){std::puts("TRENVOQ_OWNER_WORKSPACE_DIAGNOSTIC_REFUSED utf8"); return 5;}
	std::string utf8(size_t(size),'\0');
	if(WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,path.data(),int(count),utf8.data(),size,nullptr,nullptr)!=size)return 5;
	const auto message=preparation_namespace_message(utf8,{rid.dwVolumeSerialNumber,rid.nFileIndexHigh,rid.nFileIndexLow},std::string(64,'a'));
	const auto hash=digest_hex(message);
	const std::wstring name=L"tq-prep-"+std::wstring(hash.begin(),hash.end());
	const bool name_pass=!message.empty() && name==argv[2];
	const auto digest_matches=[](const std::string &value,const wchar_t *expect){
		const auto hash=digest_hex(value);
		return std::wstring(hash.begin(),hash.end())==expect;
	};
	std::string folded_path=utf8;
	for(char &c:folded_path)if(c>='a'&&c<='z')c=static_cast<char>(c-'a'+'A');
	const auto first_lf=message.find('\n'), second_lf=message.find('\n',first_lf+1), third_lf=message.find('\n',second_lf+1);
	const std::string ids=second_lf==std::string::npos||third_lf==std::string::npos?std::string():
			message.substr(second_lf+1,third_lf-second_lf-1);
	const auto scalar=[](std::wstring_view word) {
		uint32_t n=0;
		for(wchar_t c:word) n=(n<<4)|uint32_t(c<=L'9'?c-L'0':c-L'a'+10);
		return n;
	};
	const uint32_t cv=scalar(argv[8]),ch=scalar(argv[9]),cl=scalar(argv[10]);
	const auto reverse=[](uint32_t n){return ((n&255u)<<24)|((n&0xff00u)<<8)|((n&0xff0000u)>>8)|(n>>24);};
	Pin plain;
	hold(plain,install.substr(4),FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ);
	BY_HANDLE_FILE_INFORMATION ri2{};
	const bool two_native_match=read_identity(plain.h,install,true,ri2)&&same_id(rid,ri2);
	const auto lower_hex=[](uint32_t n) {
		std::string out;
		for(int shift=28;shift>=0;shift-=4)out+="0123456789abcdef"[(n>>shift)&15u];
		return out;
	};
	const std::string managed_tuple=lower_hex(cv)+":"+lower_hex(ch)+":"+lower_hex(cl);
	const std::string native_tuple=lower_hex(rid.dwVolumeSerialNumber)+":"+
			lower_hex(rid.nFileIndexHigh)+":"+lower_hex(rid.nFileIndexLow);
	std::printf("TRENVOQ_OWNER_NAMESPACE_SCALARS volume=%u high=%u low=%u high_as_low=%u low_as_high=%u volume_byteswap=%u high_byteswap=%u low_byteswap=%u native_reopen_same=%u native_format=%u expected_format=%u\n",
			unsigned(cv==rid.dwVolumeSerialNumber),unsigned(ch==rid.nFileIndexHigh),unsigned(cl==rid.nFileIndexLow),
			unsigned(ch==rid.nFileIndexLow),unsigned(cl==rid.nFileIndexHigh),
			unsigned(cv==reverse(rid.dwVolumeSerialNumber)),unsigned(ch==reverse(rid.nFileIndexHigh)),unsigned(cl==reverse(rid.nFileIndexLow)),
			unsigned(two_native_match),unsigned(ids==native_tuple),unsigned(digest_matches(managed_tuple,argv[6])));
	std::printf("TRENVOQ_OWNER_NAMESPACE_COMPONENTS path_exact=%u path_casefolded=%u volume_fileid=%u whole_message=%u hash_available=%u message_nonempty=%u\n",
			unsigned(digest_matches(utf8,argv[4])),unsigned(digest_matches(folded_path,argv[5])),
			unsigned(digest_matches(ids,argv[6])),unsigned(digest_matches(message,argv[7])),
			unsigned(hash.size()==64),unsigned(!message.empty()));
	std::printf("TRENVOQ_OWNER_NAMESPACE_PARITY exact_guid_prefix=%u folded_guid_prefix=%u exact_csharp_name=%u\n",
			unsigned(exact_prefix),unsigned(folded_prefix),unsigned(name_pass));
	if(!folded_prefix||!name_pass)return 6;
	auto ntdll=GetModuleHandleW(L"ntdll.dll");
	if (!ntdll) return 7;
	auto open=reinterpret_cast<NtCreate>(GetProcAddress(ntdll,"NtCreateFile"));
	if (!open) return 7;
	bool busy=std::wstring_view(argv[3])==L"busy";
	const auto workspace=parent+L"\\"+name;
	const bool original=probe(open,peer,workspace,name,pid.dwVolumeSerialNumber,0,busy);
	hold(alternate,parent,FILE_READ_ATTRIBUTES|READ_CONTROL|FILE_TRAVERSE,FILE_SHARE_READ|FILE_SHARE_WRITE);
	BY_HANDLE_FILE_INFORMATION observed{};
	if(!read_identity(alternate.h,parent,true,observed)||!same_id(pid,observed)||!checked_acl(alternate,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE))
		return 8;
	const bool with_traverse=probe(open,alternate,workspace,name,pid.dwVolumeSerialNumber,1,busy);
	std::printf("TRENVOQ_OWNER_WORKSPACE_DIAGNOSTIC_DONE original=%u with_traverse=%u actual_ntfs=true no_process_launch=true\n",
			unsigned(original),unsigned(with_traverse));
	return 0; // Experimental negative/positive pairing recorded by stages above.
}
