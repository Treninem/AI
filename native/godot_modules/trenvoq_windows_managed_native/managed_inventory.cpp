#include "managed_inventory.h"
#include "owned_bootstrap.h"
#include "detached_dispatcher_descriptor.h"
#include "bootstrap_leaf_policy.h"
#include "release_trust.h"

#ifdef WINDOWS_ENABLED
#include "core/crypto/hashing_context.h"
#include "core/variant/array.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winternl.h>
#include <aclapi.h>
#include <shlobj.h>
#include <new>
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
#include "core/crypto/crypto.h"
#include <sddl.h>
#include <cstddef>
#include <atomic>
#include <cstdio>
#endif
#include <cstring>

#include <array>
#include <set>
#include <string>
#include <utility>

namespace trenvoq_managed_inventory {
namespace {
struct Pin {
	HANDLE h = INVALID_HANDLE_VALUE;
	Pin() = default;
	Pin(const Pin &) = delete;
	Pin &operator=(const Pin &) = delete;
	~Pin() { if (h != INVALID_HANDLE_VALUE) CloseHandle(h); }
};

struct Row {
	const char *logical;
	const wchar_t *leaf;
	uint64_t limit;
};

constexpr Row rows[] = {
	{ "AuroraFox.exe", L"AuroraFox.exe", 256ull * 1024 * 1024 },
	{ "api/install_api.ps1", L"install_api.ps1", 8ull * 1024 * 1024 },
	{ "computer/install_computer.ps1", L"install_computer.ps1", 8ull * 1024 * 1024 },
};

DWORD pin(Pin &p, const std::wstring &path, bool directory) {
	p.h = CreateFileW(path.c_str(), directory ? FILE_READ_ATTRIBUTES : GENERIC_READ, FILE_SHARE_READ,
			nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, nullptr);
	return p.h == INVALID_HANDLE_VALUE ? GetLastError() : ERROR_SUCCESS;
}

bool identify(const Pin &p, const std::wstring &path, bool directory, BY_HANDLE_FILE_INFORMATION &info) {
	if (p.h == INVALID_HANDLE_VALUE || GetFileType(p.h) != FILE_TYPE_DISK ||
			!GetFileInformationByHandle(p.h, &info) || (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
			((info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) != directory ||
			(!directory && info.nNumberOfLinks != 1)) return false;
	wchar_t name[32768];
	DWORD n = GetFinalPathNameByHandleW(p.h, name, 32768, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
	return n != 0 && n < 32768 && path == std::wstring(name, n);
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

bool only_default_stream(const Pin &p) {
	alignas(FILE_STREAM_INFO) unsigned char storage[4096]{};
	auto *info = reinterpret_cast<FILE_STREAM_INFO *>(storage);
	return GetFileInformationByHandleEx(p.h, FileStreamInfo, storage, sizeof(storage)) &&
			info->NextEntryOffset == 0 && info->StreamNameLength == 7 * sizeof(wchar_t) &&
			std::wstring(info->StreamName, 7) == L"::$DATA";
}

uint64_t length(const BY_HANDLE_FILE_INFORMATION &i) {
	return (uint64_t(i.nFileSizeHigh) << 32) | i.nFileSizeLow;
}

bool same_file(const BY_HANDLE_FILE_INFORMATION &a, const BY_HANDLE_FILE_INFORMATION &b) {
	return a.dwVolumeSerialNumber == b.dwVolumeSerialNumber &&
			a.nFileIndexHigh == b.nFileIndexHigh && a.nFileIndexLow == b.nFileIndexLow;
}

String digest(const Pin &p, uint64_t count) {
	Ref<HashingContext> hash;
	hash.instantiate();
	if (hash->start(HashingContext::HASH_SHA256) != OK) return {};
	PackedByteArray buffer;
	uint64_t left = count;
	while (left) {
		const DWORD need = left < 65536 ? DWORD(left) : 65536;
		if (buffer.resize(need) != OK) return {};
		DWORD read = 0;
		if (!ReadFile(p.h, buffer.ptrw(), need, &read, nullptr) || read != need || hash->update(buffer) != OK) return {};
		left -= read;
	}
	unsigned char end;
	DWORD read = 0;
	if (!ReadFile(p.h, &end, 1, &read, nullptr) || read) return {};
	const PackedByteArray result = hash->finish();
	return result.size() == 32 ? String::hex_encode_buffer(result.ptr(), result.size()) : String();
}

// This version is read from the running, mapped image's version resource,
// not a script/project setting, argument, registry value, or substituted file.
String own_version() {
	HMODULE image = GetModuleHandleW(nullptr);
	if (!image) return {};
	HRSRC res = FindResourceW(image, MAKEINTRESOURCEW(1), MAKEINTRESOURCEW(16));
	if (!res || SizeofResource(image, res) < 92) return {};
	HGLOBAL loaded = LoadResource(image, res);
	const auto *raw = loaded ? static_cast<const unsigned char *>(LockResource(loaded)) : nullptr;
	if (!raw) return {};
	auto dword = [&](int pos) -> uint32_t {
		return uint32_t(raw[pos]) | (uint32_t(raw[pos + 1]) << 8) | (uint32_t(raw[pos + 2]) << 16) | (uint32_t(raw[pos + 3]) << 24);
	};
	const uint32_t header = dword(0);
	if ((header & 0xFFFF) < 92 || (header & 0xFFFF) > SizeofResource(image, res) || (header >> 16) != 52 ||
			raw[4] != 0 || raw[5] != 0) return {};
	const wchar_t key[] = L"VS_VERSION_INFO";
	for (size_t i = 0; i < sizeof(key) / sizeof(*key); ++i) {
		if (raw[6 + i * 2] != key[i] || raw[7 + i * 2] != 0) return {};
	}
	if (dword(40) != 0xFEEF04BD || dword(44) != 0x00010000) return {};
	const uint32_t ms = dword(48), ls = dword(52);
	if (ms == 0 && ls == 0) return {};
	return String::num_int64(ms >> 16) + "." + String::num_int64(ms & 0xFFFF) + "." +
			String::num_int64(ls >> 16) + "." + String::num_int64(ls & 0xFFFF);
}
} // namespace

Dictionary scan_own_install() {
	const auto version = own_version();
	if (version.is_empty()) return {};
	wchar_t own_name[32768];
	DWORD n = 32768;
	if (!QueryFullProcessImageNameW(GetCurrentProcess(), 0, own_name, &n) || n < 5 || n >= 32768) return {};
	const std::wstring own(own_name, n);
	if (own[0] < L'A' || own[0] > L'Z' || own[1] != L':' || own[2] != L'\\' ||
			own.find_first_of(L"/:", 2) != std::wstring::npos) return {};
	const auto end = own.rfind(L'\\');
	if (end <= 2 || own.substr(end + 1) != rows[0].leaf) return {};
	const std::wstring root = L"\\\\?\\" + own.substr(0, 3);
	if (GetDriveTypeW(own.substr(0, 3).c_str()) != DRIVE_FIXED) return {};
	Pin volume;
	BY_HANDLE_FILE_INFORMATION volume_info{};
	if (pin(volume, root, true) != ERROR_SUCCESS || !identify(volume, root, true, volume_info) || !ordinary_case(volume)) return {};
	DWORD serial = 0;
	wchar_t fs[16]{};
	if (!GetVolumeInformationByHandleW(volume.h, nullptr, 0, &serial, nullptr, nullptr, fs, 16) ||
			std::wstring(fs) != L"NTFS" || serial != volume_info.dwVolumeSerialNumber) return {};
	std::array<Pin, 64> ancestors;
	size_t used = 0;
	std::wstring parent = root;
	for (size_t pos = 3; pos < end;) {
		const size_t next = own.find(L'\\', pos);
		if (next == std::wstring::npos || next > end || next == pos || used >= ancestors.size()) return {};
		const auto segment = own.substr(pos, next - pos);
		if (segment.back() == L'.' || segment.back() == L' ' ||
				segment.find_first_of(L"<>|?*\"") != std::wstring::npos) return {};
		if (pos != 3) parent += L'\\';
		parent += segment;
		Pin &p = ancestors[used++];
		BY_HANDLE_FILE_INFORMATION info{};
		if (pin(p, parent, true) != ERROR_SUCCESS || !identify(p, parent, true, info) ||
				info.dwVolumeSerialNumber != serial || !ordinary_case(p)) return {};
		pos = next + 1;
	}

	std::array<Pin, 2> subdirs;
	std::array<Pin, 3> leaves;
	std::array<std::wstring, 3> paths = {
		parent + L"\\AuroraFox.exe", parent + L"\\api", parent + L"\\computer"
	};
	for (size_t i = 1; i < paths.size(); ++i) {
		Pin &dir = subdirs[i - 1];
		BY_HANDLE_FILE_INFORMATION info{};
		if (pin(dir, paths[i], true) != ERROR_SUCCESS || !identify(dir, paths[i], true, info) ||
				info.dwVolumeSerialNumber != serial || !ordinary_case(dir)) return {};
		paths[i] += L"\\";
		paths[i] += rows[i].leaf;
	}

	Array out;
	std::array<bool, 3> missing{};
	std::set<std::pair<DWORD, DWORD>> identities;
	for (size_t i = 0; i < paths.size(); ++i) {
		const DWORD error = pin(leaves[i], paths[i], false);
		Dictionary row;
		row["path"] = rows[i].logical;
		if (i && error == ERROR_FILE_NOT_FOUND) {
			missing[i] = true;
			row["state"] = "missing";
		} else {
			BY_HANDLE_FILE_INFORMATION before{}, after{};
			if (error || !identify(leaves[i], paths[i], false, before) || before.dwVolumeSerialNumber != serial ||
					!identities.emplace(before.nFileIndexHigh, before.nFileIndexLow).second ||
					!only_default_stream(leaves[i]) || length(before) > rows[i].limit || (!i && !length(before))) return {};
			const String sha = digest(leaves[i], length(before));
			if (sha.is_empty() || !identify(leaves[i], paths[i], false, after) ||
					!same_file(before, after) || length(before) != length(after) ||
					CompareFileTime(&before.ftLastWriteTime, &after.ftLastWriteTime) != 0 || !only_default_stream(leaves[i])) return {};
			row["state"] = "present";
			row["size"] = int64_t(length(before));
			row["sha256"] = sha;
		}
		out.push_back(row);
	}
	for (size_t i = 1; i < paths.size(); ++i) {
		if (missing[i]) {
			Pin check;
			if (pin(check, paths[i], false) != ERROR_FILE_NOT_FOUND) return {};
		}
	}
	Dictionary answer;
	answer["ok"] = true;
	answer["layout"] = "trenvoq.windows.managed-core.v1";
	answer["component_capable"] = true;
	answer["reparse_free"] = true;
	answer["version"] = version;
	answer["files"] = out;
	return answer;
}
} // namespace trenvoq_managed_inventory

namespace trenvoq_owned_bootstrap {
using namespace trenvoq_managed_inventory;

struct ParentPins::Impl {
	std::array<Pin, 64> directories;
	Pin image;
	Pin peer;
	BY_HANDLE_FILE_INFORMATION image_id{}, peer_id{};
	DWORD pid = 0;
	FILETIME creation{};
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	std::wstring peer_path;
	std::wstring anchor_path;
	unsigned anchor_slot = 0;
	BY_HANDLE_FILE_INFORMATION anchor_id{};
	String helper_digest;
	const uint8_t *helper = nullptr;
	DWORD helper_size = 0;
	std::atomic_bool materialize_used{false};
#endif
};

namespace {
bool hold_directory(Pin &out, const std::wstring &name, DWORD serial, DWORD share=FILE_SHARE_READ, DWORD extra_access=0) {
	out.h = CreateFileW(name.c_str(), FILE_READ_ATTRIBUTES | READ_CONTROL | extra_access, share,
			nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, nullptr);
	BY_HANDLE_FILE_INFORMATION info{};
	return identify(out, name, true, info) && info.dwVolumeSerialNumber == serial && ordinary_case(out);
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

String bytes_sha256(const uint8_t *p_bytes, DWORD p_size) {
	Ref<HashingContext> hash;
	hash.instantiate();
	if (!p_bytes || !p_size || hash->start(HashingContext::HASH_SHA256) != OK) return {};
	PackedByteArray buffer;
	DWORD offset = 0;
	while (offset < p_size) {
		const DWORD need = p_size - offset < 65536 ? p_size - offset : 65536;
		if (buffer.resize(need) != OK) return {};
		std::memcpy(buffer.ptrw(), p_bytes + offset, need);
		if (hash->update(buffer) != OK) return {};
		offset += need;
	}
	const PackedByteArray value = hash->finish();
	return value.size() == 32 ? String::hex_encode_buffer(value.ptr(), value.size()) : String();
}

BOOL CALLBACK count_dispatcher_language(HMODULE, LPCWSTR, LPCWSTR, WORD language, LONG_PTR raw) {
	auto *count=reinterpret_cast<unsigned *>(raw);
	if (language!=0x0409) return FALSE;
	++*count;
	return *count==1;
}

bool matches_hex(const String &actual, std::string_view expected) {
	return actual == String::utf8(expected.data(), expected.size());
}
} // namespace

ParentPins::ParentPins(std::unique_ptr<Impl> p_pins) : held(std::move(p_pins)) {}
ParentPins::~ParentPins() = default;

std::unique_ptr<ParentPins> ParentPins::open_read_only(
		const PackedByteArray &p_bundle, const PackedByteArray &p_bundle_signature,
		const PackedByteArray &p_target, const PackedByteArray &p_target_signature) {
	if (p_bundle.size() <= 0 || p_bundle.size() > 16384 ||
			!trenvoq_release_trust::verify_detached_signature(p_bundle, p_bundle_signature) ||
			!trenvoq_release_trust::verify_detached_signature(p_target, p_target_signature)) return {};
	const std::string_view bundle(reinterpret_cast<const char *>(p_bundle.ptr()), p_bundle.size());
	DetachedDispatcherDescriptor bound;
	if (!DescriptorReader(bundle).read(bound) ||
			!matches_hex(bytes_sha256(p_target.ptr(), p_target.size()), bound.manifest_sha256) ||
			own_version() != "1.5.0.5") return {};

	// The folder is OS-known for the current process user, never a caller
	// profile/env guess. Custom installations and missing peers are not
	// supported by this read-only draft; never create the peer here.
	const GUID local_app_data={0xf1b32785,0x6fba,0x4fcf,{0x9d,0x55,0x7b,0x8e,0x7f,0x15,0x70,0x91}};
	PWSTR local=nullptr;
	const HRESULT folder=SHGetKnownFolderPath(local_app_data, KF_FLAG_DONT_VERIFY, nullptr, &local);
	const auto folder_guard=std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)>(local, CoTaskMemFree);
	if (FAILED(folder) || !local) return {};
	const std::wstring fixed(local);
	if (fixed.size() < 4 || fixed.size() > 1024 || fixed[0] < L'A' || fixed[0] > L'Z' ||
			fixed[1] != L':' || fixed[2] != L'\\' || fixed.back() == L'\\' ||
			fixed.find_first_of(L"/:", 2) != std::wstring::npos) return {};
	const std::wstring current_expected = fixed + L"\\Programs\\AuroraFox\\AuroraFox.exe";
	wchar_t queried[1400]{};
	DWORD queried_size=1400;
	if (!QueryFullProcessImageNameW(GetCurrentProcess(),0,queried,&queried_size) ||
			std::wstring(queried,queried_size) != current_expected) return {};
	const std::wstring drive=fixed.substr(0,3);
	if (GetDriveTypeW(drive.c_str()) != DRIVE_FIXED) return {};
	const std::wstring volume=L"\\\\?\\"+drive;
	auto out=std::unique_ptr<Impl>(new(std::nothrow) Impl);
	if (!out) return {};
	BY_HANDLE_FILE_INFORMATION v{};
	if (pin(out->directories[0],volume,true) != ERROR_SUCCESS || !identify(out->directories[0],volume,true,v) ||
			!ordinary_case(out->directories[0])) return {};
	wchar_t fs[16]{};
	DWORD serial=0;
	if (!GetVolumeInformationByHandleW(out->directories[0].h,nullptr,0,&serial,nullptr,nullptr,fs,16) ||
			std::wstring(fs)!=L"NTFS" || serial!=v.dwVolumeSerialNumber) return {};
	std::wstring root=volume;
	const std::wstring install=fixed+L"\\Programs\\AuroraFox";
	unsigned depth=1;
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	const std::wstring anchor=L"\\\\?\\"+fixed;
#endif
	for (size_t pos=3;pos<install.size();) {
		size_t end=install.find(L'\\',pos);
		if (end==std::wstring::npos) end=install.size();
		const auto segment=install.substr(pos,end-pos);
		if (segment.empty() || segment.back()==L'.' || segment.back()==L' ' ||
				segment.find_first_of(L"<>|?*\"")!=std::wstring::npos || depth>=out->directories.size()) return {};
		if (pos!=3) root+=L'\\';
		root+=segment;
		DWORD extra_access=0;
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
		const bool is_anchor=root==anchor;
		if (is_anchor) extra_access=FILE_TRAVERSE;
#endif
		if (!hold_directory(out->directories[depth],root,serial,FILE_SHARE_READ,extra_access)) return {};
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
		if (is_anchor) {
			if (!identify(out->directories[depth],anchor,true,out->anchor_id) ||
					out->anchor_id.dwVolumeSerialNumber!=serial) return {};
			out->anchor_slot=depth;
			out->anchor_path=anchor;
		}
#endif
		++depth;
		pos=end+1;
	}
	const std::wstring peer=L"\\\\?\\"+fixed+L"\\TRENVOQ.ManagedUpdate";
	const std::wstring executable=root+L"\\AuroraFox.exe";
	#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	const DWORD peer_share=FILE_SHARE_READ | FILE_SHARE_WRITE;
#else
	const DWORD peer_share=FILE_SHARE_READ;
#endif
	if (!hold_directory(out->peer,peer,serial,peer_share) || !identify(out->peer,peer,true,out->peer_id) ||
			!private_owner_acl(out->peer) || pin(out->image,executable,false)!=ERROR_SUCCESS ||
			!identify(out->image,executable,false,out->image_id) || out->image_id.dwVolumeSerialNumber!=serial ||
			!only_default_stream(out->image) || length(out->image_id)==0 || length(out->image_id) > 256ull*1024*1024 ||
			!matches_hex(digest(out->image,length(out->image_id)),bound.bridge_sha256)) return {};
	BY_HANDLE_FILE_INFORMATION after{};
	if (!identify(out->image,executable,false,after) || !same_file(out->image_id,after) ||
			length(out->image_id)!=length(after) || CompareFileTime(&out->image_id.ftLastWriteTime,&after.ftLastWriteTime)!=0 ||
			!only_default_stream(out->image)) return {};

	// Bind the actual mapped image resource as well as the pinned EXE named
	// by the kernel. A later launcher must independently re-authenticate
	// predecessor inventory, target freshness and exact process/handle rights.
	const HMODULE mapped=GetModuleHandleW(nullptr);
	unsigned languages=0;
	if (!mapped || !EnumResourceLanguagesExW(mapped,MAKEINTRESOURCEW(10),MAKEINTRESOURCEW(21585),
			count_dispatcher_language,reinterpret_cast<LONG_PTR>(&languages),RESOURCE_ENUM_LN,0) || languages!=1) return {};
	const HRSRC res=FindResourceExW(mapped,MAKEINTRESOURCEW(10),MAKEINTRESOURCEW(21585),0x0409);
	if (!res || SizeofResource(mapped,res)!=bound.helper_size) return {};
	const HGLOBAL loaded=LoadResource(mapped,res);
	const auto *helper=loaded?static_cast<const uint8_t *>(LockResource(loaded)):nullptr;
	if (!matches_hex(bytes_sha256(helper,bound.helper_size),bound.helper_sha256)) return {};
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	if (!out->anchor_slot) return {};
	out->peer_path=peer;
	out->helper_digest=String::utf8(bound.helper_sha256.data(),bound.helper_sha256.size());
	out->helper=helper;
	out->helper_size=bound.helper_size;
#endif
	FILETIME exit{}, kernel{}, user{};
	out->pid=GetCurrentProcessId();
	if (!out->pid || !GetProcessTimes(GetCurrentProcess(),&out->creation,&exit,&kernel,&user)) return {};
	return std::unique_ptr<ParentPins>(new(std::nothrow) ParentPins(std::move(out)));
}

#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
namespace {
using NtCreate = NTSTATUS (NTAPI *)(PHANDLE, ACCESS_MASK, POBJECT_ATTRIBUTES, PIO_STATUS_BLOCK,
		PLARGE_INTEGER, ULONG, ULONG, ULONG, ULONG, PVOID, ULONG);
using NtSet = NTSTATUS (NTAPI *)(HANDLE, PIO_STATUS_BLOCK, PVOID, ULONG, FILE_INFORMATION_CLASS);
// Winnt.h DELETE standard access right; the Godot/MinGW translation
// unit need not expose the generic Windows DELETE macro.
constexpr ACCESS_MASK kDeleteAccess = 0x00010000u;

enum class FixtureStage : unsigned {
	input=1, payload_hash=2, own_api=3, security_descriptor=4,
	peer_open=5, peer_identity=6, peer_acl=7, nonce=8, directory=9,
	image=12, write=16, flush_before_rename=17, rename=18,
	flush_after_rename=19, reopen=20, peer_recheck=24, cleanup=25, complete=27,
};
struct FixtureReport {
	FixtureStage stage=FixtureStage::input;
	DWORD win32=0;
	ULONG native=0;
	DWORD cleanup_win32=0;
	void at(FixtureStage next) { stage=next; win32=0; native=0; }
	~FixtureReport() {
		if (stage!=FixtureStage::complete)
			std::fprintf(stderr,"TRENVOQ_WINDOWS_MATERIALIZER_REFUSED stage=%u win32=%lu ntstatus=0x%08lx cleanup_win32=%lu\n",
					static_cast<unsigned>(stage),static_cast<unsigned long>(win32),static_cast<unsigned long>(native),
					static_cast<unsigned long>(cleanup_win32));
	}
};

struct LaunchlessFixtureCleanup {
	FixtureReport &report;
	explicit LaunchlessFixtureCleanup(FixtureReport &p_report):report(p_report) {}
	Pin directory;
	Pin image;
	bool discard(Pin &p) {
		if (p.h==INVALID_HANDLE_VALUE) return true;
		FILE_DISPOSITION_INFO flag{};
		flag.DeleteFile=TRUE;
		const bool ok=SetFileInformationByHandle(p.h,FileDispositionInfo,&flag,sizeof(flag))!=0;
		if (!ok && !report.cleanup_win32) report.cleanup_win32=GetLastError();
		CloseHandle(p.h);
		p.h=INVALID_HANDLE_VALUE;
		return ok;
	}
	bool clean() {
		const bool image_ok=discard(image);
		const bool directory_ok=discard(directory);
		return image_ok && directory_ok;
	}
	~LaunchlessFixtureCleanup() { clean(); }
};

// Read/write rights are separate. Names have no slashes and are native-
// generated; an existing name is never opened with create or truncated.
bool relative_materialization_open(NtCreate create, Pin &out, HANDLE parent, std::wstring_view leaf,
		bool directory, bool creating, PSECURITY_DESCRIPTOR security, FixtureReport &report) {
	if (!create || !allowed_materialization_leaf(leaf,directory,creating) || (creating && !security)) return false;
	UNICODE_STRING name{};
	name.Buffer=const_cast<PWSTR>(leaf.data());
	name.Length=USHORT(leaf.size()*sizeof(wchar_t));
	name.MaximumLength=name.Length;
	OBJECT_ATTRIBUTES attrs{};
	attrs.Length=sizeof(attrs);
	attrs.RootDirectory=parent;
	attrs.ObjectName=&name;
	attrs.Attributes=0x40; // OBJ_CASE_INSENSITIVE. Canonical verification below remains ordinal.
	attrs.SecurityDescriptor=security;
	IO_STATUS_BLOCK io{};
	HANDLE file=INVALID_HANDLE_VALUE;
	const ACCESS_MASK access=directory?
			(FILE_ADD_FILE | FILE_LIST_DIRECTORY | FILE_TRAVERSE | FILE_READ_ATTRIBUTES | READ_CONTROL | kDeleteAccess | SYNCHRONIZE):
			(creating?(GENERIC_READ | GENERIC_WRITE | kDeleteAccess | READ_CONTROL | SYNCHRONIZE):(GENERIC_READ | READ_CONTROL | SYNCHRONIZE));
	const ULONG share=creating?FILE_SHARE_READ:(FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE);
	const ULONG options=0x00200020u|(directory?1u:0x40u); // OPEN_REPARSE_POINT | SYNCHRONOUS_IO_NONALERT
	const NTSTATUS result=create(&file,access,&attrs,&io,nullptr,FILE_ATTRIBUTE_NORMAL,share,
			creating?2u:1u,options,nullptr,0); // FILE_CREATE / FILE_OPEN
	report.native=static_cast<ULONG>(result);
	if (result!=0 || file==INVALID_HANDLE_VALUE || !file) {
		if (file && file!=INVALID_HANDLE_VALUE) CloseHandle(file);
		return false;
	}
	if (io.Information!=(creating?2u:1u)) { // FILE_CREATED / FILE_OPENED
		CloseHandle(file);
		return false;
	}
	out.h=file;
	return true;
}

// Open only the existing fixed peer leaf under the already held OS-known
// parent. A read-only identity witness and write-capable handle coexist.
constexpr std::wstring_view materializer_peer_leaf=L"TRENVOQ.ManagedUpdate";
bool open_materializer_peer(NtCreate create,const Pin &anchor,Pin &writer,FixtureReport &report) {
	if (!create || anchor.h==INVALID_HANDLE_VALUE) return false;
	UNICODE_STRING relative{};
	relative.Buffer=const_cast<PWSTR>(materializer_peer_leaf.data());
	relative.Length=USHORT(materializer_peer_leaf.size()*sizeof(wchar_t));
	relative.MaximumLength=relative.Length;
	OBJECT_ATTRIBUTES attrs{};
	attrs.Length=sizeof(attrs);
	attrs.RootDirectory=anchor.h;
	attrs.ObjectName=&relative;
	IO_STATUS_BLOCK io{};
	HANDLE opened=INVALID_HANDLE_VALUE;
	const NTSTATUS status=create(&opened,
			FILE_ADD_SUBDIRECTORY|FILE_TRAVERSE|READ_CONTROL|FILE_READ_ATTRIBUTES|SYNCHRONIZE,
			&attrs,&io,nullptr,FILE_ATTRIBUTE_NORMAL,FILE_SHARE_READ|FILE_SHARE_WRITE,
			1u,0x00200021u,nullptr,0);
	report.native=static_cast<ULONG>(status);
	if (opened && opened!=INVALID_HANDLE_VALUE) writer.h=opened;
	return status==0 && writer.h!=INVALID_HANDLE_VALUE && io.Information==1u;
}

// The no-overwrite rename remains in the source file's held directory.
bool reveal_fixture_name(NtSet set,HANDLE file,FixtureReport &report) {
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
	report.native=static_cast<ULONG>(result);
	return result==0;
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
} // namespace

bool ParentPins::materialize_then_discard_for_fixture() {
	FixtureReport report;
	if (!held || !held->helper || held->helper_size==0 ||
			held->helper_size>32u*1024*1024 || held->pid!=GetCurrentProcessId()) return false;
	if (held->materialize_used.exchange(true)) return false; // no retry with the same evidence.
	report.at(FixtureStage::payload_hash);
	if (bytes_sha256(held->helper,held->helper_size)!=held->helper_digest) return false;
	report.at(FixtureStage::own_api);
	const HMODULE native=GetModuleHandleW(L"ntdll.dll");
	if (!native) { report.win32=GetLastError(); return false; }
	const auto create=reinterpret_cast<NtCreate>(GetProcAddress(native,"NtCreateFile"));
	const auto set=reinterpret_cast<NtSet>(GetProcAddress(native,"NtSetInformationFile"));
	if (!create || !set) { report.win32=GetLastError(); return false; }
	report.at(FixtureStage::security_descriptor);
	const auto sd=std::unique_ptr<void,decltype(&LocalFree)>(fixture_descriptor(),LocalFree);
	if (!sd) { report.win32=GetLastError(); return false; }

	report.at(FixtureStage::peer_open);
	if (!held->anchor_slot || held->anchor_slot>=held->directories.size()) return false;
	const Pin &anchor=held->directories[held->anchor_slot];
	Pin writer;
	if (!open_materializer_peer(create,anchor,writer,report)) return false;
	report.at(FixtureStage::peer_identity);
	BY_HANDLE_FILE_INFORMATION anchor_now{}, peer_now{}, observed{};
	if (!identify(anchor,held->anchor_path,true,anchor_now) || !same_file(held->anchor_id,anchor_now) ||
			!identify(held->peer,held->peer_path,true,peer_now) || !same_file(held->peer_id,peer_now) ||
			!identify(writer,held->peer_path,true,observed) || !same_file(peer_now,observed) ||
			anchor_now.dwVolumeSerialNumber!=observed.dwVolumeSerialNumber) return false;
	report.at(FixtureStage::peer_acl);
	if (!ordinary_case(writer) || !private_owner_acl(writer) || !private_owner_acl(held->peer)) return false;
	report.at(FixtureStage::nonce);
	Ref<Crypto> crypto=Crypto::create();
	if (crypto.is_null()) return false;
	const auto nonce=crypto->generate_random_bytes(16);
	if (nonce.size()!=16) return false;
	const auto hex=String::hex_encode_buffer(nonce.ptr(),nonce.size());
	const auto ascii=hex.ascii();
	const std::wstring leaf=std::wstring(fixture_prefix)+std::wstring(ascii.get_data(),ascii.get_data()+ascii.length());
	const std::wstring dir=held->peer_path+L"\\"+leaf;
	LaunchlessFixtureCleanup scratch(report);
	BY_HANDLE_FILE_INFORMATION dir_pin{}, image_pin{}, revealed{};
	report.at(FixtureStage::directory);
	if (!relative_materialization_open(create,scratch.directory,writer.h,leaf,true,true,sd.get(),report) ||
			!identify(scratch.directory,dir,true,dir_pin) || dir_pin.dwVolumeSerialNumber!=held->peer_id.dwVolumeSerialNumber ||
			!ordinary_case(scratch.directory) || !private_owner_acl(scratch.directory)) return false;

	const std::wstring partial=dir+L"\\"+std::wstring(incoming_leaf);
	report.at(FixtureStage::image);
	if (!relative_materialization_open(create,scratch.image,scratch.directory.h,incoming_leaf,false,true,sd.get(),report) ||
			!identify(scratch.image,partial,false,image_pin) || image_pin.dwVolumeSerialNumber!=dir_pin.dwVolumeSerialNumber ||
			!private_owner_acl(scratch.image) || !only_default_stream(scratch.image)) return false;
	report.at(FixtureStage::write);
	for (DWORD offset=0;offset<held->helper_size;) {
		const DWORD need=held->helper_size-offset<65536?held->helper_size-offset:65536;
		DWORD written=0;
		if (!WriteFile(scratch.image.h,held->helper+offset,need,&written,nullptr)) { report.win32=GetLastError(); return false; }
		if (written!=need) return false;
		offset+=written;
	}
	report.at(FixtureStage::flush_before_rename);
	if (!FlushFileBuffers(scratch.image.h)) { report.win32=GetLastError(); return false; }
	report.at(FixtureStage::rename);
	if (!reveal_fixture_name(set,scratch.image.h,report)) return false;
	report.at(FixtureStage::flush_after_rename);
	if (!FlushFileBuffers(scratch.image.h)) { report.win32=GetLastError(); return false; }
	const std::wstring exact=dir+L"\\"+std::wstring(helper_leaf);
	{
		Pin staged;
		report.at(FixtureStage::reopen);
		if (!relative_materialization_open(create,staged,scratch.directory.h,helper_leaf,false,false,nullptr,report) ||
				!identify(staged,exact,false,revealed) || !same_file(image_pin,revealed) ||
				length(revealed)!=held->helper_size || !only_default_stream(staged) ||
				!private_owner_acl(staged) || digest(staged,held->helper_size)!=held->helper_digest) return false;
	}
	report.at(FixtureStage::peer_recheck);
	BY_HANDLE_FILE_INFORMATION peer_after{};
	if (!identify(writer,held->peer_path,true,peer_after) || !same_file(held->peer_id,peer_after) ||
			!private_owner_acl(writer)) return false;
	// The runner exercises a genuine materializer without a launch path or
	// leaving a candidate behind. Failure cleanup can delete only the two
	// handles actually created; no recursive walk and no path-based removal.
	report.at(FixtureStage::cleanup);
	if (!scratch.clean()) return false;
	report.at(FixtureStage::complete);
	return true;
}
#endif
} // namespace trenvoq_owned_bootstrap

#else
Dictionary trenvoq_managed_inventory::scan_own_install() { return Dictionary(); }
namespace trenvoq_owned_bootstrap {
struct ParentPins::Impl {};
ParentPins::ParentPins(std::unique_ptr<Impl> p_pins) : held(std::move(p_pins)) {}
ParentPins::~ParentPins() = default;
std::unique_ptr<ParentPins> ParentPins::open_read_only(
		const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &) { return {}; }
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
bool ParentPins::materialize_then_discard_for_fixture() { return false; }
#endif
}
#endif
