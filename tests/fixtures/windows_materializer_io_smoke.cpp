// Standalone disposable Windows NTFS probe for the exact materializer syscalls.
// No Godot build, secrets, application startup, or product paths.
#include "fixture_materializer_io.h"
#include "fixture_materializer_suffix.h"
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

PSECURITY_DESCRIPTOR fixture_descriptor() {
	HANDLE token=nullptr;
	if (!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token) || !token) return nullptr;
	Pin token_pin;
	token_pin.h=token;
	alignas(TOKEN_USER) unsigned char storage[4096]{};
	DWORD count=0;
	if (!GetTokenInformation(token,TokenUser,storage,sizeof(storage),&count)) return nullptr;
	const auto *user=reinterpret_cast<const TOKEN_USER *>(storage);
	LPWSTR sid=nullptr;
	if (!ConvertSidToStringSidW(user->User.Sid,&sid)) return nullptr;
	const auto guard=std::unique_ptr<wchar_t,decltype(&LocalFree)>(sid,LocalFree);
	std::wstring sddl=L"O:";
	sddl+=sid;
	sddl+=L"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;";
	sddl+=sid;
	sddl+=L")";
	PSECURITY_DESCRIPTOR out=nullptr;
	return ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(),SDDL_REVISION_1,&out,nullptr)?out:nullptr;
}

struct ProtectedLocalScratch {
	Pin directory;
	Pin image;
	Diagnostic &d;
	explicit ProtectedLocalScratch(Diagnostic &value):d(value) {}
	bool discard() {
		const bool image_ok=discard_exact(image.h,Step::image_cleanup,d);
		const bool dir_ok=discard_exact(directory.h,Step::directory_cleanup,d);
		return image_ok && dir_ok;
	}
	~ProtectedLocalScratch() { discard(); }
};

// FILE_OPEN against the held root: this cannot create or follow a reparse point.
static bool open_peer_writer(NtCreate create,const Pin &root,const Pin &held,
		const BY_HANDLE_FILE_INFORMATION &root_id,const BY_HANDLE_FILE_INFORMATION &held_id,
		const std::wstring &root_path,const std::wstring &name,Pin &writer,Diagnostic &d) {
	d.at(Step::parent_reopen);
	constexpr std::wstring_view prefix=L"tq-native-material-io-";
	if (!create || root.h==INVALID_HANDLE_VALUE || held.h==INVALID_HANDLE_VALUE ||
			name.size()!=prefix.size()+32 || std::wstring_view(name).substr(0,prefix.size())!=prefix) return false;
	for (wchar_t c : std::wstring_view(name).substr(prefix.size()))
		if (!((c>=L'0' && c<=L'9') || (c>=L'a' && c<=L'f'))) return false;
	UNICODE_STRING relative{};
	relative.Buffer=const_cast<PWSTR>(name.data());
	relative.Length=USHORT(name.size()*sizeof(wchar_t));
	relative.MaximumLength=relative.Length;
	OBJECT_ATTRIBUTES attrs{};
	attrs.Length=sizeof(attrs);
	attrs.RootDirectory=root.h;
	attrs.ObjectName=&relative;
	IO_STATUS_BLOCK io{};
	HANDLE opened=INVALID_HANDLE_VALUE;
	const NTSTATUS status=create(&opened,
			FILE_ADD_SUBDIRECTORY|FILE_TRAVERSE|READ_CONTROL|FILE_READ_ATTRIBUTES|SYNCHRONIZE,
			&attrs,&io,nullptr,FILE_ATTRIBUTE_NORMAL,FILE_SHARE_READ|FILE_SHARE_WRITE,
			1u,0x00200021u,nullptr,0);
	d.native=static_cast<ULONG>(status);
	d.information=io.Information;
	if (opened && opened!=INVALID_HANDLE_VALUE) writer.h=opened;
	if (status!=0 || writer.h==INVALID_HANDLE_VALUE || io.Information!=1u) return false;
	d.at(Step::parent_identity);
	BY_HANDLE_FILE_INFORMATION pinned_root{}, pinned_peer{}, opened_peer{};
	const std::wstring path=root_path+L"\\"+name;
	if (!read_identity(root.h,root_path,true,pinned_root) || !same_id(pinned_root,root_id) ||
			!read_identity(held.h,path,true,pinned_peer) || !same_id(pinned_peer,held_id) ||
			!read_identity(writer.h,path,true,opened_peer) || !same_id(pinned_peer,opened_peer) ||
			pinned_root.dwVolumeSerialNumber!=opened_peer.dwVolumeSerialNumber) return false;
	d.at(Step::parent_case_acl);
	return ordinary_case(writer) && private_owner_acl(writer) && private_owner_acl(held);
}

// The file's own held parent is the destination. The fixed basename can
// never name another directory, stream, or drive; do not request replacement.
static bool rename_in_held_source_directory(NtSet set,HANDLE file,Diagnostic &d) {
	if (!set || file==INVALID_HANDLE_VALUE || !allowed_materialization_leaf(helper_leaf,false,false) ||
			helper_leaf.empty() || helper_leaf.size()>=64 ||
			helper_leaf.find_first_of(L"/\\:")!=std::wstring_view::npos ||
			helper_leaf.find(wchar_t{})!=std::wstring_view::npos) return false;
	struct Rename {
		BOOLEAN replace;
		HANDLE root;
		ULONG length;
		WCHAR name[64];
	} args{};
	args.length=ULONG(helper_leaf.size()*sizeof(wchar_t));
	std::memcpy(args.name,helper_leaf.data(),args.length);
	IO_STATUS_BLOCK io{};
	const NTSTATUS result=set(file,&io,&args,ULONG(offsetof(Rename,name)+args.length),
			static_cast<FILE_INFORMATION_CLASS>(10));
	d.native=static_cast<ULONG>(result);
	d.information=io.Information;
	return result==0;
}

// Test-only preexisting target created under the same retained directory.
// Hold it with full sharing so it cannot impersonate the sharing regression.
static bool create_collision_fixture(NtCreate create,HANDLE dir,PSECURITY_DESCRIPTOR sd,
		HANDLE &out,Diagnostic &d) {
	UNICODE_STRING leaf{};
	leaf.Buffer=const_cast<PWSTR>(helper_leaf.data());
	leaf.MaximumLength=leaf.Length=USHORT(helper_leaf.size()*sizeof(wchar_t));
	OBJECT_ATTRIBUTES attrs{};
	attrs.Length=sizeof(attrs);
	attrs.RootDirectory=dir;
	attrs.ObjectName=&leaf;
	attrs.SecurityDescriptor=sd;
	IO_STATUS_BLOCK io{};
	HANDLE file=INVALID_HANDLE_VALUE;
	const NTSTATUS result=create(&file,GENERIC_READ|READ_CONTROL|kDeleteAccess|SYNCHRONIZE,&attrs,&io,
			nullptr,FILE_ATTRIBUTE_NORMAL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
			2u,0x00200060u,nullptr,0);
	d.native=static_cast<ULONG>(result);
	d.information=io.Information;
	if (file && file!=INVALID_HANDLE_VALUE) out=file;
	return result==0 && out!=INVALID_HANDLE_VALUE && io.Information==2u;
}

static bool materialize(const Pin &root,const Pin &peer,const BY_HANDLE_FILE_INFORMATION &root_id,
		const BY_HANDLE_FILE_INFORMATION &peer_id,const std::wstring &root_path,const std::wstring &peer_name,
		PSECURITY_DESCRIPTOR sd,
		const std::wstring &leaf,Diagnostic &d) {
	d.at(Step::own_api);
	const auto ntdll=GetModuleHandleW(L"ntdll.dll");
	if (!ntdll) { d.win32=GetLastError(); return false; }
	const auto create=reinterpret_cast<NtCreate>(GetProcAddress(ntdll,"NtCreateFile"));
	const auto set=reinterpret_cast<NtSet>(GetProcAddress(ntdll,"NtSetInformationFile"));
	if (!create || !set) { d.win32=GetLastError(); return false; }
	{
		// Different expected file identity must fail before any create call.
		Pin rejected;
		Diagnostic negative;
		if (open_peer_writer(create,root,peer,root_id,root_id,root_path,peer_name,rejected,negative) ||
				negative.step!=Step::parent_identity) { d=negative; return false; }
	}
	{
		// The relative open cannot create a missing name.
		Pin absent;
		Diagnostic negative;
		std::wstring missing=peer_name;
		missing.back()=missing.back()==L'0'?L'1':L'0';
		if (open_peer_writer(create,root,peer,root_id,peer_id,root_path,missing,absent,negative) ||
				negative.step!=Step::parent_reopen ||
				negative.native!=0xC0000034u || absent.h!=INVALID_HANDLE_VALUE) { d=negative; return false; }
	}
	Pin writer;
	if (!open_peer_writer(create,root,peer,root_id,peer_id,root_path,peer_name,writer,d)) return false;
	std::puts("TRENVOQ_WINDOWS_RELATIVE_PEER_OPEN_OK wrong_id_refused=true missing_not_created=true");
	const std::wstring path=root_path+L"\\"+peer_name;

	const std::wstring folder=path+L"\\"+leaf;
	ProtectedLocalScratch scratch(d);
	BY_HANDLE_FILE_INFORMATION dir_pin{}, file_pin{}, final_pin{};
	d.at(Step::directory_create);
	if (!relative_open(create,scratch.directory.h,writer.h,leaf,true,true,sd,d)) return false;
	d.at(Step::directory_identity);
	if (!read_identity(scratch.directory.h,folder,true,dir_pin) ||
			dir_pin.dwVolumeSerialNumber!=peer_id.dwVolumeSerialNumber) return false;
	d.at(Step::directory_case_acl);
	if (!ordinary_case(scratch.directory) || !private_owner_acl(scratch.directory)) return false;

	d.at(Step::image_create);
	if (!relative_open(create,scratch.image.h,scratch.directory.h,incoming_leaf,false,true,sd,d)) return false;
	d.at(Step::image_identity);
	if (!read_identity(scratch.image.h,folder+L"\\.incoming",false,file_pin) ||
			file_pin.dwVolumeSerialNumber!=dir_pin.dwVolumeSerialNumber) return false;
	d.at(Step::image_acl);
	if (!private_owner_acl(scratch.image)) return false;
	d.at(Step::initial_stream);
	if (!has_only_default_stream(scratch.image.h,d)) return false;

	std::array<uint8_t,131109> bytes{};
	for (size_t i=0;i<bytes.size();++i) bytes[i]=static_cast<uint8_t>((i*29+3)&255);
	d.at(Step::write);
	if (!write_fixed(scratch.image.h,bytes.data(),DWORD(bytes.size()),d)) return false;
	d.at(Step::flush_before_rename);
	if (!flush_exact(scratch.image.h,d)) return false;
	d.at(Step::rename);
	{
		// Destruction order/explicit disposition ensures the create-only target
		// is removed before the held scratch directory even on refusal.
		ProtectedLocalScratch conflict(d);
		if (!create_collision_fixture(create,scratch.directory.h,sd,conflict.image.h,d)) return false;
		const std::wstring target=folder+L"\\"+std::wstring(helper_leaf);
		BY_HANDLE_FILE_INFORMATION before{}, after{}, incoming{};
		if (!read_identity(conflict.image.h,target,false,before) ||
				!private_owner_acl(conflict.image) || same_id(before,file_pin) ||
				rename_in_held_source_directory(set,scratch.image.h,d) ||
				d.native!=0xC0000035u ||
				!read_identity(conflict.image.h,target,false,after) || !same_id(before,after) ||
				before.nFileSizeHigh || before.nFileSizeLow || after.nFileSizeHigh || after.nFileSizeLow ||
				!read_identity(scratch.image.h,folder+L"\\.incoming",false,incoming) || !same_id(incoming,file_pin) ||
				!conflict.discard()) return false;
		std::puts("TRENVOQ_WINDOWS_SAME_DIRECTORY_NO_OVERWRITE_OK collision_refused=true exact_ids_retained=true");
	}
	d.at(Step::rename);
	if (!rename_in_held_source_directory(set,scratch.image.h,d)) return false;
	d.at(Step::flush_after_rename);
	if (!flush_exact(scratch.image.h,d)) return false;
	{
		Pin reopened;
		d.at(Step::reopen);
		if (!relative_open(create,reopened.h,scratch.directory.h,helper_leaf,false,false,nullptr,d)) return false;
		d.at(Step::reopened_identity);
		if (!read_identity(reopened.h,folder+L"\\"+std::wstring(helper_leaf),false,final_pin) ||
				!same_id(file_pin,final_pin) || final_pin.nFileSizeHigh || final_pin.nFileSizeLow!=bytes.size()) return false;
		d.at(Step::reopened_stream_acl);
		if (!has_only_default_stream(reopened.h,d) || !private_owner_acl(reopened)) return false;
		d.at(Step::reopened_digest);
		std::array<uint8_t,131109> got{};
		DWORD count=0;
		if (!ReadFile(reopened.h,got.data(),DWORD(got.size()),&count,nullptr)) { d.win32=GetLastError(); return false; }
		if (count!=bytes.size() || got!=bytes) return false;
	}
	d.at(Step::parent_recheck);
	BY_HANDLE_FILE_INFORMATION again{};
	if (!read_identity(writer.h,path,true,again) || !same_id(again,peer_id) || !private_owner_acl(writer)) return false;
	if (!scratch.discard()) { d.at(d.cleanup_step); return false; }
	d.at(Step::complete);
	return true;
}

static int refuse_setup(unsigned stage,const char *reason,DWORD code=0) {
	std::fprintf(stderr,"TRENVOQ_NATIVE_MATERIALIZER_SETUP_REFUSED step=%u reason=%s win32=%lu\n",
			stage,reason,static_cast<unsigned long>(code));
	return 2;
}

int wmain() {
	wchar_t ci[12]{}, raw[1024]{};
	const DWORD n=GetEnvironmentVariableW(L"RUNNER_TEMP",raw,1024);
	if (GetEnvironmentVariableW(L"GITHUB_ACTIONS",ci,12)!=4 || std::wstring_view(ci)!=L"true") return refuse_setup(101,"actions_guard");
	if (n<4 || n>=1024 || raw[1]!=L':' || raw[2]!=L'\\') return refuse_setup(102,"runner_temp_invalid");
	const std::wstring base(raw,n);
	if (base.find(L'/')!=std::wstring::npos || GetDriveTypeW(base.substr(0,3).c_str())!=DRIVE_FIXED) return refuse_setup(103,"runner_temp_not_fixed_drive");
	const std::wstring root=L"\\\\?\\"+base;
	Pin temp;
	temp.h=CreateFileW(root.c_str(),FILE_READ_ATTRIBUTES|FILE_TRAVERSE,FILE_SHARE_READ|FILE_SHARE_WRITE,
			nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,nullptr);
	if (temp.h==INVALID_HANDLE_VALUE) return refuse_setup(104,"open_runner_temp",GetLastError());
	BY_HANDLE_FILE_INFORMATION temp_id{};
	if (!GetFileInformationByHandle(temp.h,&temp_id)) return refuse_setup(105,"runner_temp_identity",GetLastError());
	if ((temp_id.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)!=0 ||
			(temp_id.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)==0 || GetFileType(temp.h)!=FILE_TYPE_DISK) return refuse_setup(106,"runner_temp_reparse_or_non_directory");
	std::array<wchar_t,1600> resolved{};
	const DWORD canonical=GetFinalPathNameByHandleW(temp.h,resolved.data(),DWORD(resolved.size()),FILE_NAME_NORMALIZED|VOLUME_NAME_DOS);
	if (!canonical || canonical>=resolved.size()) return refuse_setup(107,"runner_temp_canonical_query",GetLastError());
	if (std::wstring_view(resolved.data(),canonical)!=root) return refuse_setup(108,"runner_temp_ordinal_spelling");
	wchar_t fs[16]{};
	if (!GetVolumeInformationByHandleW(temp.h,nullptr,0,nullptr,nullptr,nullptr,fs,16)) return refuse_setup(109,"runner_temp_filesystem_query",GetLastError());
	if (std::wstring_view(fs)!=L"NTFS") return refuse_setup(110,"runner_temp_not_ntfs");
	FILETIME birth{}, exit{}, kernel{}, user{};
	if (!GetProcessTimes(GetCurrentProcess(),&birth,&exit,&kernel,&user)) return refuse_setup(111,"process_creation_clock",GetLastError());
	const auto encoded=encode_fixture_suffix({uint32_t(GetCurrentProcessId()),uint32_t(birth.dwHighDateTime),
			uint32_t(birth.dwLowDateTime),uint32_t(GetTickCount())});
	const wchar_t *suffix=encoded.data();
	if (!fixture_directory_leaf(std::wstring(fixture_prefix)+suffix))
		return refuse_setup(112,"owned_suffix_format");

	const std::wstring peer_name=std::wstring(L"tq-native-material-io-")+suffix;
	const std::wstring peer_path=root+L"\\"+peer_name;
	const auto sd=std::unique_ptr<void,decltype(&LocalFree)>(fixture_descriptor(),LocalFree);
	if (!sd) return refuse_setup(113,"private_security_descriptor",GetLastError());
	SECURITY_ATTRIBUTES attrs{sizeof(SECURITY_ATTRIBUTES),sd.get(),FALSE};
	if (!CreateDirectoryW(peer_path.c_str(),&attrs)) return refuse_setup(114,"create_only_fixture_peer",GetLastError());
	bool result=false;
	Diagnostic diag;
	{
		Pin peer;
		peer.h=CreateFileW(peer_path.c_str(),FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE,
				nullptr,OPEN_EXISTING,FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
		const std::wstring leaf=std::wstring(fixture_prefix)+suffix;
		BY_HANDLE_FILE_INFORMATION peer_id{};
		diag.at(Step::parent_identity);
		if (peer.h==INVALID_HANDLE_VALUE) diag.win32=GetLastError();
		else if (read_identity(peer.h,peer_path,true,peer_id) && ordinary_case(peer) && private_owner_acl(peer))
			result=materialize(temp,peer,temp_id,peer_id,root,peer_name,sd.get(),leaf,diag);
	}
	const bool deleted=RemoveDirectoryW(peer_path.c_str())!=0; // never recursive / never pre-existing
	diag.print();
	if (!result || !deleted) return 1;
	std::puts("TRENVOQ_WINDOWS_NATIVE_MATERIAL_IO_OK actual_ntfs=true synthetic_payload_bytes=131109 no_process_launch=true");
	return 0;
}
