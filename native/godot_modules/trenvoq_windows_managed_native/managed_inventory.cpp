#include "ordinary_interrupted_trial.h"
#include "ordinary_prior_startup_policy.h"
#include "ordinary_registered_root.h"
#include "ordinary_core_asset_rows.h"
#include "ordinary_committed_main_health_wire.h"
#include "ordinary_main_accept.h"
#include "ordinary_candidate_probation_wire.h"
#include "ordinary_selector_record.h"
#include "ordinary_probation_wire.h"
#include "ordinary_stage_offer.h"
#include "managed_cache_client_wire.h"
#include "managed_inventory.h"
#include "owned_bootstrap.h"
#include "owned_cache_control_wire.h"
#include "detached_dispatcher_descriptor.h"
#include "signed_owner_inventory.h"
#include "owner_preparation_name.h"
#include "owner_private_diagnostic.h"
#include "managed_cache_handoff_wire.h"
#include "bootstrap_leaf_policy.h"
#include "release_trust.h"

#ifdef WINDOWS_ENABLED
#include <algorithm>
#include "core/crypto/hashing_context.h"
#include "core/crypto/crypto.h"
#include "core/variant/array.h"
#include "core/string/print_string.h"
#include "core/os/os.h"
#include "scene/main/node.h"
#include "scene/main/scene_tree.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include "ordinary_known_folder.h"
#include <winternl.h>
#include "owned_file_digest_io.h"
#if defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION)
#include "review_owned_candidate_offline_wfp.h"
#endif
#include <aclapi.h>
#include <shlobj.h>
#include <new>
#include <mutex>
#include <atomic>
#include <vector>
#include <process.h>
#include <sddl.h>
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
#include <cstddef>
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
	mutable std::mutex digest_cursor;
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
	// Native admission retains the same image across several independent
	// digests. A synchronous NT file handle keeps its position at EOF.
	// Serialize only the cursor on this exact retained object.
	const std::lock_guard<std::mutex> cursor(p.digest_cursor);
	Ref<HashingContext> hash;
	hash.instantiate();
	if (hash->start(HashingContext::HASH_SHA256) != OK) return {};
	PackedByteArray buffer;
	if (!trenvoq_read_owned_digest_exact(p.h,count,[&](const uint8_t *bytes,DWORD size) {
		if (buffer.resize(size)!=OK) return false;
		std::memcpy(buffer.ptrw(),bytes,size);
		return hash->update(buffer)==OK;
	})) return {};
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
	std::atomic_bool spawn_used{false};
	DWORD pid = 0;
	FILETIME creation{};
	std::wstring lease_peer_path, install_path;
	unsigned install_slot = 0;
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

bool private_owner_acl(const Pin &p,int expected_ace_flags=-1) {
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
				(expected_ace_flags>=0 && ace->Header.AceFlags!=expected_ace_flags) ||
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
	return open_read_only_bound(p_bundle,p_bundle_signature,p_target,p_target_signature,false);
}
std::unique_ptr<ParentPins> ParentPins::open_read_only_bound(
		const PackedByteArray &p_bundle, const PackedByteArray &p_bundle_signature,
		const PackedByteArray &p_target, const PackedByteArray &p_target_signature,bool cache) {
	if (p_bundle.size() <= 0 || p_bundle.size() > 16384 ||
			!trenvoq_release_trust::verify_detached_signature(p_bundle, p_bundle_signature) ||
			!trenvoq_release_trust::verify_detached_signature(p_target, p_target_signature)) return {};
	const std::string_view bundle(reinterpret_cast<const char *>(p_bundle.ptr()), p_bundle.size());
	DetachedDispatcherDescriptor bound;
	if (!DescriptorReader(bundle).read(bound,cache?DescriptorPurpose::retained_cache:DescriptorPurpose::diagnostic) ||
			!matches_hex(bytes_sha256(p_target.ptr(), p_target.size()), bound.manifest_sha256) ||
			own_version() != "1.5.0.5") return {};

	// The folder is OS-known for the current process user, never a caller
	// profile/env guess. Custom installations and missing peers are not
	// supported by this read-only draft; never create the peer here.
	PWSTR local=nullptr;
	const HRESULT folder=SHGetKnownFolderPath(trenvoq_ordinary_known_folder::local_app_data<GUID>(), KF_FLAG_DONT_VERIFY, nullptr, &local);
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
	// Ordinary v3 needs relative read-only traversal from this exact pin;
	// it never acquires directory-add access or expands the peer's shares.
	if (!hold_directory(out->peer,peer,serial,cache?FILE_SHARE_READ:peer_share,cache?FILE_TRAVERSE:0) ||
			!identify(out->peer,peer,true,out->peer_id) ||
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
	out->lease_peer_path=peer;
	out->install_path=root;
	out->install_slot=depth-1;
	out->pid=GetCurrentProcessId();
	if (!out->pid || !GetProcessTimes(GetCurrentProcess(),&out->creation,&exit,&kernel,&user)) return {};
	return std::unique_ptr<ParentPins>(new(std::nothrow) ParentPins(std::move(out)));
}




std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::verify(
		const PackedByteArray &bridge,const PackedByteArray &bridge_signature,
		const PackedByteArray &bundle,const PackedByteArray &bundle_signature,
		const PackedByteArray &target,const PackedByteArray &target_signature) {
	return verify_bound(bridge,bridge_signature,bundle,bundle_signature,target,target_signature,false);
}
std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::verify_retained_cache(
		const PackedByteArray &bridge,const PackedByteArray &bridge_signature,
		const PackedByteArray &bundle,const PackedByteArray &bundle_signature,
		const PackedByteArray &target,const PackedByteArray &target_signature) {
	return verify_bound(bridge,bridge_signature,bundle,bundle_signature,target,target_signature,true);
}
std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::prepare_ordinary_owner_from_signed_offer(
		const PackedByteArray &bridge,const PackedByteArray &bridge_sig,
		const PackedByteArray &target,const PackedByteArray &target_sig,
		const PackedByteArray &bundle,const PackedByteArray &bundle_sig,const String &checked_latest) {
	constexpr int64_t max_catalog=8*1024*1024, signature=512;
	if(bridge.size()<2||bridge.size()>max_catalog||target.size()<2||target.size()>max_catalog||
			bundle.size()<2||bundle.size()>16384||bridge_sig.size()!=signature||
			target_sig.size()!=signature||bundle_sig.size()!=signature||checked_latest.length()>23)return {};
	const PackedByteArray prior=bridge,prior_sig=bridge_sig,successor=target,successor_sig=target_sig,
			binding=bundle,binding_sig=bundle_sig;
	const auto as_view=[](const PackedByteArray &p) {
		return std::string_view(reinterpret_cast<const char *>(p.ptr()),p.size());
	};
	if(!trenvoq_release_trust::verify_detached_signature(prior,prior_sig)||
			!trenvoq_release_trust::verify_detached_signature(successor,successor_sig)||
			!trenvoq_release_trust::verify_detached_signature(binding,binding_sig))return {};
	DetachedDispatcherDescriptor desc;
	if(!DescriptorReader(as_view(binding)).read(desc,DescriptorPurpose::retained_cache))return {};
	const auto target_hash=bytes_sha256(successor.ptr(),DWORD(successor.size())).ascii();
	const auto latest=checked_latest.ascii();
	owner_inventory::ApprovedOrdinaryTarget approval;
	if(!owner_inventory::rebind_ordinary_approved_documents(as_view(prior),as_view(successor),desc,
			std::string_view(target_hash.get_data(),target_hash.length()),
			std::string_view(latest.get_data(),latest.length()),approval))return {};
	return verify_ordinary_retained_inputs(prior,prior_sig,binding,binding_sig,successor,successor_sig,approval);
}

bool SignedOwnerInventoryPins::preview_signed_ordinary_offer(
		const PackedByteArray &bridge,const PackedByteArray &bridge_sig,
		const PackedByteArray &target,const PackedByteArray &target_sig,
		const PackedByteArray &bundle,const PackedByteArray &bundle_sig,const String &checked_latest) {
	return bool(prepare_ordinary_owner_from_signed_offer(bridge,bridge_sig,target,target_sig,bundle,bundle_sig,checked_latest));
}



std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::verify_ordinary_retained_inputs(
		const PackedByteArray &bridge,const PackedByteArray &bridge_signature,
		const PackedByteArray &bundle,const PackedByteArray &bundle_signature,
		const PackedByteArray &target,const PackedByteArray &target_signature,
		const owner_inventory::ApprovedOrdinaryTarget &expected) {
	const auto approved=expected;
	if(!approved.valid())return {};
	return verify_bound(bridge,bridge_signature,bundle,bundle_signature,target,target_signature,true,&approved);
}
std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::verify_bound(
		const PackedByteArray &bridge,const PackedByteArray &bridge_signature,
		const PackedByteArray &bundle,const PackedByteArray &bundle_signature,
		const PackedByteArray &target,const PackedByteArray &target_signature,bool cache,
		const owner_inventory::ApprovedOrdinaryTarget *approved) {
	const auto deny=[](unsigned stage) -> std::unique_ptr<SignedOwnerInventoryPins> {
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
		std::fprintf(stderr,"TRENVOQ_WINDOWS_OWNER_WITNESS_DENIED phase=%u\n",stage);
#else
		(void)stage;
#endif
		return {};
	};
	constexpr int64_t max_manifest=8*1024*1024;
	constexpr int64_t sig_bytes=512;
	if (bridge.size()<2 || bridge.size()>max_manifest || target.size()<2 || target.size()>max_manifest ||
			bundle.size()<2 || bundle.size()>16384 || bridge_signature.size()!=sig_bytes ||
			bundle_signature.size()!=sig_bytes || target_signature.size()!=sig_bytes) return deny(1);
	const PackedByteArray prior=bridge, prior_sig=bridge_signature, binding=bundle,
			binding_sig=bundle_signature, successor=target, successor_sig=target_signature;
	if (!trenvoq_release_trust::verify_detached_signature(prior,prior_sig)) return deny(2);
	auto pins=ParentPins::open_read_only_bound(binding,binding_sig,successor,successor_sig,cache);
	if (!pins || !pins->held || pins->held->pid!=GetCurrentProcessId()) return deny(3);
	DetachedDispatcherDescriptor bound;
	if (!DescriptorReader(std::string_view(reinterpret_cast<const char *>(binding.ptr()),binding.size())).read(bound,cache?DescriptorPurpose::retained_cache:DescriptorPurpose::diagnostic))
		return deny(4);
	const auto &source=pins->held->image;
	const auto &source_id=pins->held->image_id;
	const auto image_sha=digest(source,length(source_id)).ascii();
	const auto successor_sha=bytes_sha256(successor.ptr(),successor.size()).ascii();
	if (image_sha.length()!=64 || successor_sha.length()!=64) return deny(5);
	owner_inventory::CandidateRows candidate;
	if (!owner_inventory::matches(
				std::string_view(reinterpret_cast<const char *>(prior.ptr()),prior.size()),
				std::string_view(reinterpret_cast<const char *>(successor.ptr()),successor.size()),
				bound,std::string_view(successor_sha.get_data(),successor_sha.length()),
				std::string_view(image_sha.get_data(),image_sha.length()),length(source_id)
				,&candidate,approved)) return deny(6);
	BY_HANDLE_FILE_INFORMATION after{};
	if (!GetFileInformationByHandle(source.h,&after) || !same_file(source_id,after) ||
			length(source_id)!=length(after) || CompareFileTime(&source_id.ftLastWriteTime,&after.ftLastWriteTime)!=0 ||
			!only_default_stream(source)) return deny(7);
	std::vector<uint8_t> wire;
	if (!cache && !encode_signed_diagnostic(wire,successor.ptr(),successor.size(),successor_sig.ptr(),successor_sig.size(),bound.target_version))
		return deny(8);
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	std::fprintf(stderr,"TRENVOQ_WINDOWS_OWNER_WITNESS_VERIFIED\n");
#endif
	auto result=std::unique_ptr<SignedOwnerInventoryPins>(new(std::nothrow) SignedOwnerInventoryPins(std::move(pins),
			String::utf8(bound.helper_sha256.data(),bound.helper_sha256.size()),bound.helper_size,std::move(wire)));
	if(result&&cache) {
		const auto nibble=[](char c){return c<='9'?c-'0':10+c-'a';};
		for(std::size_t i=0;i<32;++i)result->retained_cache_manifest[i]=uint8_t(16*nibble(bound.manifest_sha256[2*i])+nibble(bound.manifest_sha256[2*i+1]));
		result->retained_cache_issuer_binding=std::shared_ptr<const uint8_t>(new(std::nothrow) uint8_t(0));
		if(!result->retained_cache_issuer_binding)return deny(8);
		result->retained_cache_control_envelopes={prior,prior_sig,successor,successor_sig,binding,binding_sig};
		if(approved) {
			// Different authorization channel from TQB3. Hash exact signed
			// byte pairs with fixed lengths and policy domain, not JSON.
			Ref<HashingContext> seal;
			seal.instantiate();
			if(seal.is_null()||seal->start(HashingContext::HASH_SHA256)!=OK)return deny(8);
			constexpr char domain[]="TRENVOQ-ORDINARY-EXPECTED-ENVELOPES-1";
			PackedByteArray domain_bytes;
			if(domain_bytes.resize(sizeof(domain)-1)!=OK)return deny(8);
			for(std::size_t i=0;i<sizeof(domain)-1;++i)domain_bytes.ptrw()[i]=uint8_t(domain[i]);
			if(seal->update(domain_bytes)!=OK)return deny(8);
			for(const auto &part:result->retained_cache_control_envelopes) {
				PackedByteArray length_tag;
				if(length_tag.resize(4)!=OK)return deny(8);
				const auto n=uint32_t(part.size());
				for(unsigned i=0;i<4;++i)length_tag.ptrw()[i]=uint8_t(n>>(8*i));
				if(seal->update(length_tag)!=OK||seal->update(part)!=OK)return deny(8);
			}
			const auto finished=seal->finish();
			if(finished.size()!=32)return deny(8);
			ordinary_seal::Digest hash{};
			std::copy(finished.ptr(),finished.ptr()+32,hash.begin());
			if(!ordinary_seal::encode(*approved,hash,result->retained_ordinary_approval))return deny(8);
			result->ordinary_candidate_rows=std::move(candidate);
			result->ordinary_signed_target=*approved;
			const auto bridge_hash=bytes_sha256(prior.ptr(),prior.size()).ascii();
			if(!trenvoq_ordinary_selector::digest(std::string_view(bridge_hash.get_data(),bridge_hash.length()),
					result->ordinary_signed_previous))return deny(8);
		}
		result->retained_cache_role=true;
	}
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	if(result&&!cache) {
		result->review_signed_bridge=prior; result->review_signed_bridge_sig=prior_sig;
		result->review_signed_rows=std::move(candidate);
	}
#endif
	return result;
}

#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
namespace {
std::atomic_uint32_t diagnostic_fixture_lease_status{0xffffffffu};
}
uint32_t fixture_dispatcher_lease_status() { return diagnostic_fixture_lease_status.load(); }
#endif
struct ExistingDispatcherOwnerLease::Impl {
	Pin workspace, lease;
	std::wstring path;
	DWORD volume=0;
};
ExistingDispatcherOwnerLease::ExistingDispatcherOwnerLease(std::unique_ptr<Impl> p_pins):held(std::move(p_pins)) {}
ExistingDispatcherOwnerLease::~ExistingDispatcherOwnerLease() = default;

std::unique_ptr<ExistingDispatcherOwnerLease> SignedOwnerInventoryPins::try_hold_existing_dispatcher_owner_lease() const {
	if (!pins || !pins->held || pins->held->pid!=GetCurrentProcessId()) return {};
	const auto &source=*pins->held;
	if (!source.install_slot || source.install_slot>=source.directories.size()) return {};
	BY_HANDLE_FILE_INFORMATION root{}, peer{};
	if (!identify(source.directories[source.install_slot],source.install_path,true,root) ||
			!identify(source.peer,source.lease_peer_path,true,peer) || !same_file(peer,source.peer_id) ||
			root.dwVolumeSerialNumber!=peer.dwVolumeSerialNumber || !ordinary_case(source.peer) ||
			!private_owner_acl(source.peer,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)) return {};
	// Match C# Inspect exactly: FILE_NAME_NORMALIZED | VOLUME_NAME_GUID.
	std::array<wchar_t,4096> guid_path{};
	const DWORD guid_length=GetFinalPathNameByHandleW(source.directories[source.install_slot].h,
			guid_path.data(),DWORD(guid_path.size()),FILE_NAME_NORMALIZED|VOLUME_NAME_GUID);
	if (!guid_length || guid_length>=guid_path.size() ||
			std::wstring_view(guid_path.data(),guid_length).substr(0,11)!=L"\\\\?\\Volume{") return {};
	const auto *wide=guid_path.data();
	const int count=static_cast<int>(guid_length);
	const int n=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,wide,count,nullptr,0,nullptr,nullptr);
	if (n<=0 || n>4096) return {};
	std::string canonical(size_t(n),'\0');
	if (WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,wide,count,canonical.data(),n,nullptr,nullptr)!=n) return {};
	const auto sha=digest(source.image,length(source.image_id)).ascii();
	const auto message=preparation_namespace_message(canonical,
			{root.dwVolumeSerialNumber,root.nFileIndexHigh,root.nFileIndexLow},
			std::string_view(sha.get_data(),sha.length()));
	if (message.empty()) return {};
	const auto suffix=bytes_sha256(reinterpret_cast<const uint8_t *>(message.data()),DWORD(message.size())).ascii();
	if (suffix.length()!=64) return {};
	const std::wstring name=L"tq-prep-"+std::wstring(suffix.get_data(),suffix.get_data()+suffix.length());
	const std::wstring workspace_path=source.lease_peer_path+L"\\"+name;
	const auto native=GetModuleHandleW(L"ntdll.dll");
	if (!native) return {};
	using OpenNative=NTSTATUS (NTAPI *)(PHANDLE,ACCESS_MASK,POBJECT_ATTRIBUTES,PIO_STATUS_BLOCK,
			PLARGE_INTEGER,ULONG,ULONG,ULONG,ULONG,PVOID,ULONG);
	const auto open=reinterpret_cast<OpenNative>(GetProcAddress(native,"NtCreateFile"));
	if (!open) return {};
	const auto open_existing=[open](Pin &out,const Pin &parent,std::wstring_view leaf,bool dir) {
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
		// Exact existing C# authority: directory shared R/W, lease exclusive.
		// FILE_OPEN only; neither lease nor workspace is ever created here.
		const NTSTATUS status=open(&got,dir?0x001200A7u:0xc0120000u,&attrs,&io,
				nullptr,0,dir?3u:0u,1u,0x00200020u,nullptr,0);
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
		if (!dir && leaf==L"owner.lease") {
			diagnostic_fixture_lease_status.store(static_cast<ULONG>(status));
			std::fprintf(stderr,"TRENVOQ_WINDOWS_OWNER_LEASE_OPEN_STATUS ntstatus=0x%08lx\n",
					static_cast<unsigned long>(static_cast<ULONG>(status)));
		}
#endif
		if (got && got!=INVALID_HANDLE_VALUE) out.h=got;
		return status==0 && io.Information==1u && out.h!=INVALID_HANDLE_VALUE;
	};
	auto result=std::unique_ptr<ExistingDispatcherOwnerLease::Impl>(new(std::nothrow) ExistingDispatcherOwnerLease::Impl);
	if (!result) return {};
	BY_HANDLE_FILE_INFORMATION ws{}, lease{}, retained_peer{}, retained_ws{}, retained_root{};
	if (!open_existing(result->workspace,source.peer,name,true) ||
			!identify(result->workspace,workspace_path,true,ws) || !ordinary_case(result->workspace) ||
			ws.dwVolumeSerialNumber!=peer.dwVolumeSerialNumber ||
			!private_owner_acl(result->workspace,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE) ||
			!open_existing(result->lease,result->workspace,L"owner.lease",false) ||
			!identify(result->lease,workspace_path+L"\\owner.lease",false,lease) ||
			lease.dwVolumeSerialNumber!=ws.dwVolumeSerialNumber ||
			!private_owner_acl(result->lease,0) || !only_default_stream(result->lease) ||
			!identify(result->workspace,workspace_path,true,retained_ws) || !same_file(ws,retained_ws) ||
			!identify(source.peer,source.lease_peer_path,true,retained_peer) || !same_file(peer,retained_peer) ||
			!identify(source.directories[source.install_slot],source.install_path,true,retained_root) || !same_file(root,retained_root)) return {};
	result->path=workspace_path;
	result->volume=ws.dwVolumeSerialNumber;
	return std::unique_ptr<ExistingDispatcherOwnerLease>(new(std::nothrow) ExistingDispatcherOwnerLease(std::move(result)));
}

#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
namespace {
std::atomic_uint32_t diagnostic_fixture_spawned{0}, diagnostic_fixture_resumed{0};
}
uint64_t fixture_dispatcher_attempt_counts() {
	return (uint64_t(diagnostic_fixture_spawned.load())<<32)|diagnostic_fixture_resumed.load();
}
#endif
struct SuspendedOwnedDispatcher::Impl {
	std::unique_ptr<ExistingDispatcherOwnerLease> lease;
	Pin image, directory, scratch;
	Pin process, thread, job;
	Pin input, output, error;
	Pin ordinary_cache_server,ordinary_cache_owner_proof;
	std::atomic_bool ordinary_cache_control_sent{false};
	std::wstring ordinary_cache_address;
	trenvoq_owned_cache_control::Header ordinary_cache_control_header{};
	std::shared_ptr<const uint8_t> ordinary_cache_issuer_binding;
	std::atomic_bool ordinary_cache_control_used{false};
	std::atomic_bool ordinary_cache_issue_used{false};
	FILETIME creation{};
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	const SignedOwnerInventoryPins *review_issuer=nullptr;
	std::atomic_bool review_original_sent{false};
	std::atomic_bool review_offer_used{false};
	struct ReviewCandidatePins {
		Pin generations, generation, api, computer;
		std::array<Pin,3> files;
		std::wstring image_path;
		BY_HANDLE_FILE_INFORMATION image_id{};
		trenvoq_owned_candidate::Hash stage_nonce{};
	};
	std::unique_ptr<ReviewCandidatePins> review_candidate;
// Read only the two anonymous pipes created for this exact held Job.
struct ReviewLaunchDrain {
	std::array<char,4096> pending{};
	std::string tail;
	std::size_t total=0;
	unsigned marks=0;
	bool pull(HANDLE pipe) {
		DWORD available=0,read=0;
		if(!PeekNamedPipe(pipe,nullptr,0,nullptr,&available,nullptr))
			return GetLastError()==ERROR_BROKEN_PIPE;
		if(!available)return true;
		const auto wanted=DWORD(std::min<size_t>(pending.size(),available));
		if(!ReadFile(pipe,pending.data(),wanted,&read,nullptr)||!read||read>wanted)return false;
		total+=read;
		if(total>256u*1024u)return false;
		tail.append(pending.data(),read);
		constexpr std::string_view token="TRENVOQ_MAIN_CHILD_TRACE_";
		for(char phase='1';phase<='9';++phase) {
			std::string marker(token);marker+=phase;marker+='\n';
			if(tail.find(marker)!=std::string::npos)marks|=1u<<unsigned(phase-'1');
		}
		if(tail.size()>64)tail.erase(0,tail.size()-64);
		return true;
	}
};
	struct ReviewMainChild {
		Pin process, thread, job, scratch;
		Pin input, output, error, local_ready_server;
		std::wstring engine_log;
		ReviewLaunchDrain engine_stdout,engine_stderr;
		trenvoq_fixture_main_ticket::ApprovedTicket ticket;
		PackedByteArray detached_ticket, detached_signature;
		DWORD pid=0;
		FILETIME birth{};
		bool resumed=false; // only an independently admitted offline launcher can change this
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
		std::unique_ptr<trenvoq_fixture_offline::Scope> offline;
#endif
		std::atomic_bool resume_used{false};
		std::atomic_bool ticket_send_attempted{false};
		std::atomic_bool ticket_sent{false};
		std::atomic_bool observation_used{false};
		~ReviewMainChild() {
			if(job.h!=INVALID_HANDLE_VALUE){CloseHandle(job.h);job.h=INVALID_HANDLE_VALUE;}
			const bool exited=process.h==INVALID_HANDLE_VALUE||WaitForSingleObject(process.h,2000)==WAIT_OBJECT_0;
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
			// A stalled terminate must not remove this exact child's network
			// blocks early. The dynamic engine dies when the fixture parent exits.
			if(!exited&&offline) (void)offline.release();
#else
			(void)exited;
#endif
		}
	};
	std::atomic_bool review_main_created{false};
	std::unique_ptr<ReviewMainChild> review_main;
#endif
	struct Exchange;
	static unsigned __stdcall worker(void *p);
	~Impl() {
		// Kill-on-last-close first, while image and lease are still owned.
		if (job.h!=INVALID_HANDLE_VALUE) { CloseHandle(job.h); job.h=INVALID_HANDLE_VALUE; }
		if (process.h!=INVALID_HANDLE_VALUE) {
			if (WaitForSingleObject(process.h,0)==WAIT_TIMEOUT) TerminateProcess(process.h,1);
			WaitForSingleObject(process.h,2000);
		}
	}
};
SuspendedOwnedDispatcher::SuspendedOwnedDispatcher(std::unique_ptr<Impl> p_pins):held(std::move(p_pins)) {}
SuspendedOwnedDispatcher::~SuspendedOwnedDispatcher() = default;

namespace {
bool make_owned_ordinary_cache_server(Pin &out,std::wstring &name,bool control_reader=false,bool control_overlapped=false,bool probation=false,bool main=false) {
	Ref<Crypto> crypto=Crypto::create();
	if(crypto.is_null())return false;
	const auto entropy=crypto->generate_random_bytes(16);
	if(entropy.size()!=16)return false;
	constexpr char hex[]="0123456789abcdef";
	name=main?LR"(\\.\pipe\trenvoq-owned-candidate-main-)":probation?LR"(\\.\pipe\trenvoq-owned-candidate-ordinary-)":control_reader?LR"(\\.\pipe\trenvoq-owned-cache-control-)":LR"(\\.\pipe\trenvoq-owned-cache-)";
	for(unsigned i=0;i<16;++i) {
		name+=wchar_t(hex[entropy[i]>>4]);
		name+=wchar_t(hex[entropy[i]&15]);
	}
	Pin token;
	if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token.h))return false;
	alignas(TOKEN_USER) unsigned char storage[4096]{};
	DWORD got=0;
	if(!GetTokenInformation(token.h,TokenUser,storage,sizeof(storage),&got))return false;
	const auto *user=reinterpret_cast<const TOKEN_USER *>(storage);
	wchar_t *sid=nullptr;
	if(!ConvertSidToStringSidW(user->User.Sid,&sid)||!sid)return false;
	const auto release_sid=std::unique_ptr<wchar_t,decltype(&LocalFree)>(sid,LocalFree);
	std::wstring sddl=L"O:";sddl+=sid;sddl+=L"D:P(A;;FA;;;SY)(A;;FA;;;";sddl+=sid;sddl+=L")";
	PSECURITY_DESCRIPTOR descriptor=nullptr;
	if(!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(),SDDL_REVISION_1,&descriptor,nullptr))return false;
	const auto release_descriptor=std::unique_ptr<void,decltype(&LocalFree)>(descriptor,LocalFree);
	SECURITY_ATTRIBUTES attrs{};attrs.nLength=sizeof(attrs);attrs.lpSecurityDescriptor=descriptor;
	out.h=CreateNamedPipeW(name.c_str(),(control_reader?PIPE_ACCESS_INBOUND:PIPE_ACCESS_DUPLEX)|FILE_FLAG_FIRST_PIPE_INSTANCE|
			(control_overlapped?FILE_FLAG_OVERLAPPED:0),
			PIPE_TYPE_BYTE|PIPE_READMODE_BYTE|(control_reader?PIPE_WAIT:PIPE_NOWAIT)|PIPE_REJECT_REMOTE_CLIENTS,1,4096,4096,0,&attrs);
	DWORD flags=0;
	return out.h!=INVALID_HANDLE_VALUE&&GetHandleInformation(out.h,&flags)&&!(flags&HANDLE_FLAG_INHERIT);
}
}
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::create_suspended_existing_dispatcher_once() {
	return retained_cache_role?nullptr:create_suspended_owned_once();
}
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::create_suspended_retained_cache_once() {
	return retained_cache_role?create_suspended_owned_once():nullptr;
}
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::create_suspended_owned_once() {
#if defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
	struct ReviewLaunchPhase {
		int gate=1;
		~ReviewLaunchPhase() {
			if(gate) print_line(vformat("TRENVOQ_REVIEW_LAUNCH_GATE gate=%d",gate));
		}
	} phase;
#endif
#define TQ_LAUNCH_GATE(n) TQ_LAUNCH_GATE_IMPL(n)
#if defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
#define TQ_LAUNCH_GATE_IMPL(n) phase.gate=n
#else
#define TQ_LAUNCH_GATE_IMPL(n) ((void)0)
#endif
	if (!pins || !pins->held || !helper_size || helper_size>32u*1024u*1024u || helper_sha.length()!=64 ||
			pins->held->spawn_used.exchange(true)) return {};
	auto owned=std::unique_ptr<SuspendedOwnedDispatcher::Impl>(new(std::nothrow) SuspendedOwnedDispatcher::Impl);
	if (!owned) return {};
	TQ_LAUNCH_GATE(2);
	owned->lease=try_hold_existing_dispatcher_owner_lease();
	if (!owned->lease) return {}; // No process or IPC when lease is missing/busy.
	const auto &scope=*owned->lease->held;
	// Follow the managed owner’s quiescent external phase, not its pointer
	// authority. Inspect only fixed filenames under exact retained parents.
	TQ_LAUNCH_GATE(3);
	Pin generations;
	const auto store=scope.path+L"\\.tq-generations";
	const auto missing=[](const std::wstring &path) {
		const DWORD attr=GetFileAttributesW(path.c_str());
		return attr==INVALID_FILE_ATTRIBUTES && GetLastError()==ERROR_FILE_NOT_FOUND;
	};
	const auto &source=*pins->held;
	if (!hold_directory(generations,store,scope.volume) ||
			!private_owner_acl(generations,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE) ||
			!missing(scope.path+L"\\active") || !missing(store+L"\\pending.v2") ||
			!missing(source.install_path+L"\\.tq-generations") ||
			!missing(source.install_path+L"\\active") || !missing(source.install_path+L"\\owner.lease")) return {};
	TQ_LAUNCH_GATE(4);
	const std::wstring folder=scope.path+L"\\.tq-dispatcher";
	const std::wstring scratch=scope.path+L"\\.tq-dispatcher-scratch";
	const std::wstring image=folder+L"\\"+std::wstring(helper_leaf);
	if (!hold_directory(owned->directory,folder,scope.volume) || !hold_directory(owned->scratch,scratch,scope.volume) ||
			!private_owner_acl(owned->directory,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE) ||
			!private_owner_acl(owned->scratch,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE) ||
			pin(owned->image,image,false)!=ERROR_SUCCESS) return {};
	TQ_LAUNCH_GATE(5);
	BY_HANDLE_FILE_INFORMATION exact{};
	if (!identify(owned->image,image,false,exact) || exact.dwVolumeSerialNumber!=scope.volume ||
			length(exact)!=helper_size || !only_default_stream(owned->image) || !private_owner_acl(owned->image,0) ||
			digest(owned->image,helper_size)!=helper_sha) return {};
	// Query only the two already-pinned private directories. No user scope.
	TQ_LAUNCH_GATE(6);
	const auto only_names=[](const std::wstring &dir,std::wstring_view sole) {
		WIN32_FIND_DATAW entry{};
		const auto f=FindFirstFileW((dir+L"\\*").c_str(),&entry);
		if (f==INVALID_HANDLE_VALUE) return sole.empty() && GetLastError()==ERROR_FILE_NOT_FOUND;
		bool seen=false, good=true;
		DWORD tail=ERROR_NO_MORE_FILES;
		do {
			const std::wstring_view name(entry.cFileName);
			if (name==L"." || name==L"..") continue;
			if (seen || name!=sole || (entry.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))) { good=false; break; }
			seen=true;
		} while (FindNextFileW(f,&entry));
		if (good) tail=GetLastError();
		FindClose(f);
		return good && tail==ERROR_NO_MORE_FILES && (seen==!sole.empty());
	};
	if (!only_names(folder,helper_leaf) || !only_names(scratch,{})) return {};
	TQ_LAUNCH_GATE(7);
	std::array<wchar_t,1024> windows{};
	const UINT len=GetWindowsDirectoryW(windows.data(),UINT(windows.size()));
	if (len<4 || len>=windows.size() || windows[1]!=L':' || windows[2]!=L'\\') return {};
	const std::wstring root(windows.data(),len);
	if (root.find_first_of(L"\"\r\n")!=std::wstring::npos || image.find_first_of(L"\"\r\n")!=std::wstring::npos ||
			scratch.find_first_of(L"\"\r\n")!=std::wstring::npos) return {};
	std::wstring environment;
	auto append=[&environment](std::wstring_view key,const std::wstring &value) {
		environment.append(key);environment.append(value);environment+=L'\0';
	};
	append(L"APPDATA=",scratch);append(L"LOCALAPPDATA=",scratch);append(L"PATH=",root+L"\\System32");
	append(L"SystemRoot=",root);append(L"TEMP=",scratch);append(L"TMP=",scratch);
	append(L"USERPROFILE=",scratch);append(L"WINDIR=",root);environment+=L'\0';
	std::wstring command=L"\""+image+L"\""; // only generated argv[0]; exact lpApplicationName

	TQ_LAUNCH_GATE(8);
	owned->job.h=CreateJobObjectW(nullptr,nullptr);
	if (!owned->job.h) { owned->job.h=INVALID_HANDLE_VALUE; return {}; }
	JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
	limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE|JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
	limits.BasicLimitInformation.ActiveProcessLimit=1;
	if (!SetInformationJobObject(owned->job.h,JobObjectExtendedLimitInformation,&limits,sizeof(limits))) return {};
	TQ_LAUNCH_GATE(9);
	if(retained_cache_role) {
		if(!make_owned_ordinary_cache_server(owned->ordinary_cache_server,owned->ordinary_cache_address))return {};
		owned->ordinary_cache_issuer_binding=retained_cache_issuer_binding;
	}
	Pin child_input, child_output, child_error;
	const auto one_pipe=[](Pin &parent,Pin &child,bool child_reads) {
		Pin endpoint;
		Pin &r=child_reads?endpoint:parent;
		Pin &w=child_reads?parent:endpoint;
		if (!CreatePipe(&r.h,&w.h,nullptr,4096) ||
				!DuplicateHandle(GetCurrentProcess(),endpoint.h,GetCurrentProcess(),&child.h,
						0,TRUE,DUPLICATE_SAME_ACCESS)) return false;
		DWORD parent_flags=0, child_flags=0;
		return GetHandleInformation(parent.h,&parent_flags) && !(parent_flags & HANDLE_FLAG_INHERIT) &&
				GetHandleInformation(child.h,&child_flags) && (child_flags & HANDLE_FLAG_INHERIT);
	};
	if(retained_cache_role) {
		// Inbound server becomes the helper's only stdin. Only the exact
		// app opens the private overlapped writer, before the child exists.
		Pin reader;
		std::wstring control_address;
		if(!make_owned_ordinary_cache_server(reader,control_address,true,retained_ordinary_approval[0]!=0))return {};
		owned->input.h=CreateFileW(control_address.c_str(),GENERIC_WRITE,0,nullptr,OPEN_EXISTING,
				FILE_FLAG_OVERLAPPED|SECURITY_SQOS_PRESENT|SECURITY_IDENTIFICATION,nullptr);
		ULONG actual_client=0;
		DWORD parent_flags=0,child_flags=0;
		if(owned->input.h==INVALID_HANDLE_VALUE||
				!GetNamedPipeClientProcessId(reader.h,&actual_client)||actual_client!=GetCurrentProcessId()||
				!GetHandleInformation(owned->input.h,&parent_flags)||(parent_flags&HANDLE_FLAG_INHERIT)||
				!DuplicateHandle(GetCurrentProcess(),reader.h,GetCurrentProcess(),&child_input.h,0,TRUE,DUPLICATE_SAME_ACCESS)||
				!GetHandleInformation(child_input.h,&child_flags)||!(child_flags&HANDLE_FLAG_INHERIT))return {};
	}
	if ((!retained_cache_role&&!one_pipe(owned->input,child_input,true)) ||
			!one_pipe(owned->output,child_output,false) ||
			!one_pipe(owned->error,child_error,false)) return {};
	TQ_LAUNCH_GATE(10);
	std::array<HANDLE,3> inherited={child_input.h,child_output.h,child_error.h};
	STARTUPINFOEXW start{};
	start.StartupInfo.cb=sizeof(start);
	start.StartupInfo.dwFlags=STARTF_USESTDHANDLES;
	start.StartupInfo.hStdInput=inherited[0];
	start.StartupInfo.hStdOutput=inherited[1];
	start.StartupInfo.hStdError=inherited[2];
	SIZE_T bytes=0;
	InitializeProcThreadAttributeList(nullptr,2,0,&bytes);
	if (!bytes || bytes>65536) return {};
	std::vector<ULONG_PTR> buffer((bytes+sizeof(ULONG_PTR)-1)/sizeof(ULONG_PTR));
	auto *attrs=reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer.data());
	if (!InitializeProcThreadAttributeList(attrs,2,0,&bytes)) return {};
	struct AttributeListCleanup {
		LPPROC_THREAD_ATTRIBUTE_LIST value;
		~AttributeListCleanup() { DeleteProcThreadAttributeList(value); }
	} attributes{attrs};
	// Windows PROC_THREAD_ATTRIBUTE_JOB_LIST; attach before any child code.
	constexpr DWORD_PTR job_list=0x0002000du;
	if (!UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,inherited.data(),sizeof(inherited),nullptr,nullptr) ||
			!UpdateProcThreadAttribute(attrs,0,job_list,&owned->job.h,sizeof(HANDLE),nullptr,nullptr)) return {};
	start.lpAttributeList=attrs;
	TQ_LAUNCH_GATE(11);
	PROCESS_INFORMATION actual{};
	if (!CreateProcessW(image.c_str(),command.data(),nullptr,nullptr,TRUE,
			CREATE_SUSPENDED|EXTENDED_STARTUPINFO_PRESENT|CREATE_NO_WINDOW|CREATE_UNICODE_ENVIRONMENT,
			environment.data(),scratch.c_str(),&start.StartupInfo,&actual)) return {};
	owned->process.h=actual.hProcess;owned->thread.h=actual.hThread;
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	++diagnostic_fixture_spawned;
#endif
	TQ_LAUNCH_GATE(12);
	BOOL in_job=FALSE;
	FILETIME birth{}, exit{}, kernel{}, user{};
	std::array<wchar_t,32768> queried{};
	DWORD cap=DWORD(queried.size());
	if (!actual.dwProcessId || GetProcessId(owned->process.h)!=actual.dwProcessId ||
			GetProcessIdOfThread(owned->thread.h)!=actual.dwProcessId || GetThreadId(owned->thread.h)!=actual.dwThreadId ||
			!IsProcessInJob(owned->process.h,owned->job.h,&in_job) || !in_job ||
			WaitForSingleObject(owned->process.h,0)!=WAIT_TIMEOUT ||
			!GetProcessTimes(owned->process.h,&birth,&exit,&kernel,&user) || (!birth.dwLowDateTime && !birth.dwHighDateTime) ||
			!QueryFullProcessImageNameW(owned->process.h,0,queried.data(),&cap) || !cap || cap>=queried.size()) return {};
	owned->creation=birth;
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	if(!retained_cache_role)owned->review_issuer=this;
#endif
	TQ_LAUNCH_GATE(13);
	std::wstring mapped(queried.data(),cap);
	if (mapped.rfind(L"\\\\?\\",0)!=0) mapped=L"\\\\?\\"+mapped;
	Pin observed;
	BY_HANDLE_FILE_INFORMATION current{};
	if (mapped!=image || pin(observed,mapped,false)!=ERROR_SUCCESS ||
			!identify(observed,image,false,current) || !same_file(exact,current) || length(current)!=helper_size ||
			!only_default_stream(observed) || digest(observed,helper_size)!=helper_sha) return {};
	// Only the already authenticated ordinary-purpose helper gets these
	// initial kernel objects. Failure drops the exact Job while suspended;
	// process-owned duplicates are reclaimed by Windows, not by locator.
	if(retained_cache_role) {
		using namespace trenvoq_owned_cache_control;
		Control control{};
		control.owner_pid=source.pid;
		control.owner_birth=(uint64_t(source.creation.dwHighDateTime)<<32)|source.creation.dwLowDateTime;
		constexpr std::wstring_view issuance_prefix=LR"(\\.\pipe\trenvoq-owned-cache-)";
		const std::wstring_view address=owned->ordinary_cache_address;
		if(address.size()!=issuance_prefix.size()+32||address.substr(0,issuance_prefix.size())!=issuance_prefix)return {};
		const auto nibble=[](wchar_t c)->int {
			return c>=L'0'&&c<=L'9'?int(c-L'0'):c>=L'a'&&c<=L'f'?int(c-L'a'+10):-1;
		};
		for(std::size_t i=0;i<control.route.size();++i) {
			const auto at=issuance_prefix.size()+2*i;
			const int a=nibble(address[at]),b=nibble(address[at+1]);
			if(a<0||b<0)return {};
			control.route[i]=uint8_t(16*a+b);
		}
		for(std::size_t i=0;i<control.lengths.size();++i) {
			const auto &body=retained_cache_control_envelopes[2*i];
			const auto &sig=retained_cache_control_envelopes[2*i+1];
			if(body.size()<2||body.size()>int64_t(i==2?MaxDescriptor:MaxCatalog)||sig.size()!=int64_t(SignatureBytes))return {};
			control.lengths[i]=uint32_t(body.size());
		}
		const std::array<HANDLE,static_cast<std::size_t>(Slot::Count)> sources{
			source.directories[source.install_slot].h,source.image.h,source.peer.h,scope.workspace.h,
			owned->directory.h,owned->image.h,scope.lease.h,
		};
		for(std::size_t i=0;i<sources.size();++i) {
			const bool reduced_workspace=i==static_cast<std::size_t>(Slot::ReadOnlyWorkspace);
			HANDLE in_child=nullptr;
			if(sources[i]==INVALID_HANDLE_VALUE||!DuplicateHandle(GetCurrentProcess(),sources[i],owned->process.h,&in_child,
					reduced_workspace?0x001200A0u:0u,FALSE,reduced_workspace?0u:DUPLICATE_SAME_ACCESS))return {};
			control.locators[i]=reinterpret_cast<ULONG_PTR>(in_child);
		}
		if(!encode_header(control,owned->ordinary_cache_control_header))return {};
	}
	// Still suspended, returns no handles or capability to resume. The next
	// phase must own bounded private request/reply before it can permit resume.
	TQ_LAUNCH_GATE(0);
	return std::unique_ptr<SuspendedOwnedDispatcher>(new(std::nothrow) SuspendedOwnedDispatcher(std::move(owned)));
}

bool SignedOwnerInventoryPins::write_retained_cache_control_once(SuspendedOwnedDispatcher &child,unsigned deadline_ms) {
	using namespace trenvoq_owned_cache_control;
	if(!retained_cache_role||!child.held||!retained_cache_issuer_binding||
			child.held->ordinary_cache_issuer_binding!=retained_cache_issuer_binding||
			deadline_ms<250||deadline_ms>10000||child.held->ordinary_cache_control_used.exchange(true))return false;
	auto &owned=*child.held;
	const auto fail=[&]() {
		// Never release owned pins/lease while the exact helper could still
		// use them. The scoped Job remains kill-on-close.
		if(owned.job.h!=INVALID_HANDLE_VALUE&&!TerminateJobObject(owned.job.h,1)) { CloseHandle(owned.job.h);owned.job.h=INVALID_HANDLE_VALUE; }
		WaitForSingleObject(owned.process.h,2000);
		if(owned.input.h!=INVALID_HANDLE_VALUE) { CloseHandle(owned.input.h);owned.input.h=INVALID_HANDLE_VALUE; }
		return false;
	};
	const auto live=[&]() {
		BOOL inside=FALSE;
		FILETIME birth{},exit{},kernel{},user{};
		return WaitForSingleObject(owned.process.h,0)==WAIT_TIMEOUT&&
			IsProcessInJob(owned.process.h,owned.job.h,&inside)&&inside&&
			GetProcessTimes(owned.process.h,&birth,&exit,&kernel,&user)&&CompareFileTime(&birth,&owned.creation)==0;
	};
	if(owned.input.h==INVALID_HANDLE_VALUE||owned.ordinary_cache_control_header[0]!='T'||!live())return fail();
	Pin event;
	event.h=CreateEventW(nullptr,TRUE,FALSE,nullptr);
	if(!event.h){event.h=INVALID_HANDLE_VALUE;return fail();}
	const uint64_t deadline=GetTickCount64()+deadline_ms;
	if(retained_ordinary_approval[0]!=0) {
		// One fixed readiness-to-read marker, not update readiness or an
		// authorization result. Keep the parent stdin client alive until
		// the ordinary child has observed the kernel connector.
		std::array<char,4> marker{};
		while(live()&&GetTickCount64()<deadline) {
			DWORD ready=0,got=0;
			if(!PeekNamedPipe(owned.output.h,nullptr,0,nullptr,&ready,nullptr)||ready>marker.size())return fail();
			if(ready==marker.size()) {
				if(!ReadFile(owned.output.h,marker.data(),DWORD(marker.size()),&got,nullptr)||got!=marker.size())return fail();
				break;
			}
			Sleep(1);
		}
		if(marker!=std::array<char,4>{'T','Q','B','S'})return fail();
	}
	const auto write=[&](const uint8_t *p,std::size_t n) {
		for(std::size_t off=0;off<n;) {
			const auto now=GetTickCount64();
			if(now>=deadline||!live()||!ResetEvent(event.h))return false;
			const DWORD chunk=DWORD(std::min<std::size_t>(n-off,4096));
			OVERLAPPED op{};op.hEvent=event.h;
			DWORD done=0;
			if(!WriteFile(owned.input.h,p+off,chunk,&done,&op)) {
				if(GetLastError()!=ERROR_IO_PENDING)return false;
				HANDLE waited[]={event.h,owned.process.h};
				if(WaitForMultipleObjects(2,waited,FALSE,DWORD(deadline-now))!=WAIT_OBJECT_0) {
					CancelIoEx(owned.input.h,&op);
					// Drain this invocation's canceled local kernel operation
					// before destroying its OVERLAPPED and buffer. The child
					// reader belongs solely to this Job; close it first.
					if(owned.job.h!=INVALID_HANDLE_VALUE&&!TerminateJobObject(owned.job.h,1)) { CloseHandle(owned.job.h);owned.job.h=INVALID_HANDLE_VALUE; }
					GetOverlappedResult(owned.input.h,&op,&done,TRUE);
					return false;
				}
				if(!GetOverlappedResult(owned.input.h,&op,&done,FALSE))return false;
			}
			if(!done||done>chunk)return false;
			off+=done;
		}
		return true;
	};
	if(!write(owned.ordinary_cache_control_header.data(),HeaderBytes))return fail();
	for(const auto &part:retained_cache_control_envelopes)
		if(!write(part.ptr(),std::size_t(part.size())))return fail();
	if(GetTickCount64()>=deadline||!live())return fail();
	// This is the writer/client end, not the server. Closing it signals
	// the single-message EOF expected by the child's bounded parser.
	CloseHandle(owned.input.h);owned.input.h=INVALID_HANDLE_VALUE;
	owned.ordinary_cache_control_sent=true;
	return true;
}

bool SignedOwnerInventoryPins::issue_retained_cache_to_connected_helper_once(SuspendedOwnedDispatcher &child,unsigned deadline_ms) {
	using namespace managed_cache_handoff;
	if(!retained_cache_role||!pins||!pins->held||!child.held||!retained_cache_issuer_binding||
			child.held->ordinary_cache_issuer_binding!=retained_cache_issuer_binding||
			!child.held->lease||!child.held->lease->held||deadline_ms<250||deadline_ms>10000||
			child.held->ordinary_cache_issue_used.exchange(true))return false;
	auto &owned=*child.held;
	const auto &scope=*owned.lease->held;
	const HANDLE pipe=owned.ordinary_cache_server.h;
	const DWORD pid=GetProcessId(owned.process.h);
	const uint64_t deadline=GetTickCount64()+deadline_ms;
	const auto abort=[&]() {
		if(owned.ordinary_cache_server.h!=INVALID_HANDLE_VALUE) {
			CloseHandle(owned.ordinary_cache_server.h);owned.ordinary_cache_server.h=INVALID_HANDLE_VALUE;
		}
		TerminateJobObject(owned.job.h,1);
		WaitForSingleObject(owned.process.h,2000);
		return false;
	};
	const auto own_live=[&]() {
		BOOL inside=FALSE;
		FILETIME birth{},exit{},kernel{},user{};
		return pid&&WaitForSingleObject(owned.process.h,0)==WAIT_TIMEOUT&&
			IsProcessInJob(owned.process.h,owned.job.h,&inside)&&inside&&
			GetProcessTimes(owned.process.h,&birth,&exit,&kernel,&user)&&CompareFileTime(&birth,&owned.creation)==0;
	};
	const auto peer_live=[&]() {
		ULONG actual=0;
		return own_live()&&GetNamedPipeClientProcessId(pipe,&actual)&&actual==pid;
	};
	if(pipe==INVALID_HANDLE_VALUE||scope.lease.h==INVALID_HANDLE_VALUE||!own_live()||
			!owned.ordinary_cache_control_sent.load()||owned.ordinary_cache_address.size()<32)return abort();
	// The helper must create and own its reverse proof server. Never pass
	// a preconnected duplicate; kernel provenance must report this app.
	const auto proof_name=std::wstring(LR"(\\.\pipe\trenvoq-owner-proof-)")+
			owned.ordinary_cache_address.substr(owned.ordinary_cache_address.size()-32);
	for(;;) {
		if(!own_live()||GetTickCount64()>=deadline)return abort();
		owned.ordinary_cache_owner_proof.h=CreateFileW(proof_name.c_str(),GENERIC_WRITE,0,nullptr,OPEN_EXISTING,
				FILE_FLAG_OVERLAPPED|SECURITY_SQOS_PRESENT|SECURITY_IDENTIFICATION,nullptr);
		if(owned.ordinary_cache_owner_proof.h!=INVALID_HANDLE_VALUE)break;
		const DWORD why=GetLastError();
		if(why!=ERROR_FILE_NOT_FOUND&&why!=ERROR_PIPE_BUSY)return abort();
		Sleep(1);
	}
	ULONG proof_server=0;
	DWORD proof_flags=0;
	if(!GetNamedPipeServerProcessId(owned.ordinary_cache_owner_proof.h,&proof_server)||proof_server!=pid||
			!GetHandleInformation(owned.ordinary_cache_owner_proof.h,&proof_flags)||(proof_flags&HANDLE_FLAG_INHERIT)||
			!own_live())return abort();
	while(!peer_live()) {
		if(!own_live()||GetTickCount64()>=deadline)return abort();
		ULONG actual=0;
		if(GetNamedPipeClientProcessId(pipe,&actual)&&actual!=pid)return abort();
		if(!ConnectNamedPipe(pipe,nullptr)) {
			const DWORD why=GetLastError();
			if(why!=ERROR_PIPE_CONNECTED&&why!=ERROR_PIPE_LISTENING)return abort();
		}
		if(!peer_live())Sleep(1);
	}
	const auto copy_exact=[&](uint8_t *bytes,DWORD amount,bool write) {
		DWORD cursor=0;
		while(cursor<amount&&GetTickCount64()<deadline&&peer_live()) {
			DWORD copied=0;
			const BOOL ok=write?WriteFile(pipe,bytes+cursor,amount-cursor,&copied,nullptr):
					ReadFile(pipe,bytes+cursor,amount-cursor,&copied,nullptr);
			if(!ok&&GetLastError()!=ERROR_NO_DATA)return false;
			if(copied>amount-cursor)return false;
			cursor+=copied;
			if(!copied)Sleep(1);
		}
		return cursor==amount;
	};
	Digest challenge{};
	if(!copy_exact(challenge.data(),DWORD(challenge.size()),false))return abort();
	// Re-pin the mapped helper after rendezvous and before duplication.
	std::array<wchar_t,32768> queried{};
	DWORD cap=DWORD(queried.size());
	if(!QueryFullProcessImageNameW(owned.process.h,0,queried.data(),&cap)||!cap||cap>=queried.size())return abort();
	std::wstring mapped(queried.data(),cap);
	if(mapped.rfind(LR"(\\?\)",0)!=0)mapped=LR"(\\?\)"+mapped;
	const auto expected=scope.path+LR"(\.tq-dispatcher\)"+std::wstring(helper_leaf);
	Pin image_now;
	BY_HANDLE_FILE_INFORMATION held_id{},now_id{};
	if(mapped!=expected||!identify(owned.image,expected,false,held_id)||pin(image_now,mapped,false)!=ERROR_SUCCESS||
			!identify(image_now,expected,false,now_id)||!same_file(held_id,now_id)||length(now_id)!=helper_size||
			!only_default_stream(image_now)||digest(image_now,helper_size)!=helper_sha||!peer_live())return abort();
	// Same kernel-authenticated issuance pipe, same challenge and deadline.
	// Ordinary factory mints this immutable approval independently. An
	// unacknowledged or mismatched seal never receives a duplicate lease.
	if(retained_ordinary_approval[0]!=0) {
		ordinary_seal::Exchange approval_frame{};
		ordinary_seal::Confirmation confirmation{};
		if(!ordinary_seal::frame_for_authenticated_peer(retained_ordinary_approval,challenge,approval_frame)||
				!copy_exact(approval_frame.data(),DWORD(approval_frame.size()),true)||
				!copy_exact(confirmation.data(),DWORD(confirmation.size()),false)||
				!ordinary_seal::exact_peer_confirmation(confirmation,challenge,retained_ordinary_approval)||
				!peer_live())return abort();
	}
	HANDLE transferred=nullptr;
	if(!DuplicateHandle(GetCurrentProcess(),scope.lease.h,owned.process.h,&transferred,0,FALSE,DUPLICATE_SAME_ACCESS))return abort();
	Receipt receipt{};
	if(!encode(receipt,reinterpret_cast<ULONG_PTR>(transferred),challenge,retained_cache_manifest)||
			!copy_exact(receipt.data(),DWORD(receipt.size()),true))return abort();
	Ack ack{};
	if(!copy_exact(ack.data(),DWORD(ack.size()),false)||!valid_ack(ack,challenge,retained_cache_manifest)||!peer_live())return abort();
	// Keep the verified app-owned pipe for ordinary cache input only.
	// Review bootstrap still closes exactly as before. No TQCS is sent
	// until the caller owns a real cache client and UI transfer lifetime.
	if(retained_ordinary_approval[0]==0) {
		CloseHandle(owned.ordinary_cache_server.h);owned.ordinary_cache_server.h=INVALID_HANDLE_VALUE;
	}
	return true;
}

std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::begin_retained_cache_custody_once(unsigned deadline_ms) {
	if(!retained_cache_role||!retained_cache_issuer_binding||!pins||!pins->held||
			deadline_ms<1000||deadline_ms>10000)return {};
	// Recheck the currently executing installed owner, not a caller PID.
	const auto &source=*pins->held;
	FILETIME own_birth{},own_exit{},own_kernel{},own_user{};
	if(source.pid!=GetCurrentProcessId()||
			!GetProcessTimes(GetCurrentProcess(),&own_birth,&own_exit,&own_kernel,&own_user)||
			CompareFileTime(&own_birth,&source.creation)!=0)return {};
	const uint64_t deadline=GetTickCount64()+deadline_ms;
	auto child=create_suspended_retained_cache_once();
	if(!child||!child->held||!child->held->lease||!child->held->lease->held)return {};
	auto &owned=*child->held;
	const auto budget=[&]() {
		const auto now=GetTickCount64();
		return now<deadline?unsigned(deadline-now):0u;
	};
	const DWORD pid=GetProcessId(owned.process.h);
	BOOL in_job=FALSE;
	FILETIME birth{},exit{},kernel{},user{};
	if(budget()<500||!pid||GetProcessIdOfThread(owned.thread.h)!=pid||
			!IsProcessInJob(owned.process.h,owned.job.h,&in_job)||!in_job||
			WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT||
			!GetProcessTimes(owned.process.h,&birth,&exit,&kernel,&user)||CompareFileTime(&birth,&owned.creation)!=0||
			ResumeThread(owned.thread.h)!=1)return {};
	// Child process/Job/lease remain owned across control EOF, reciprocal
	// kernel provenance, and original-lease ACK. Any failure destroys Job.
	if(!write_retained_cache_control_once(*child,budget())||
			!issue_retained_cache_to_connected_helper_once(*child,budget())||
			!budget()||WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT)return {};
	return child;
}


#include "ordinary_root_identity_windows.inc"
#include "ordinary_selector_root_read.inc"
#include "ordinary_selector_writer.inc"
#include "ordinary_interrupted_trial_recovery.inc"

#include "ordinary_owned_main_peer.inc"
struct SignedOwnerInventoryPins::CacheSession {
	using Client=trenvoq_retained_cache_wire::Client<CacheSession>;
	std::unique_ptr<SuspendedOwnedDispatcher> child;
	std::unique_ptr<Client> client;
	const uint64_t expires=GetTickCount64()+45u*60u*1000u;
	uint64_t operation_end=0;
	DWORD owner_thread=GetCurrentThreadId();
	const trenvoq_ordinary_stage::Target manifest;
	const owner_inventory::CandidateRows signed_rows;
	struct StagedCandidate {
		Pin generations, generation, api, computer;
		std::array<Pin,3> files;
		std::wstring image;
		BY_HANDLE_FILE_INFORMATION image_id{};
		trenvoq_ordinary_stage::Leaf leaf{};
	};
	std::unique_ptr<StagedCandidate> staged;
	struct ProbationChild {
		Pin input,reply,job,process,thread;
		FILETIME birth{};
		DWORD pid=0;
		~ProbationChild() {
			if(job.h!=INVALID_HANDLE_VALUE) {CloseHandle(job.h);job.h=INVALID_HANDLE_VALUE;}
			if(process.h!=INVALID_HANDLE_VALUE&&WaitForSingleObject(process.h,2000)!=WAIT_OBJECT_0) {
				TerminateProcess(process.h,1);
				WaitForSingleObject(process.h,2000);
			}
		}
	};
	std::unique_ptr<ProbationChild> verified_probation; // minted only on exact live TQPR
	std::unique_ptr<ProbationChild> verified_main_trial; // TQMH from distinct exact job only
	uint64_t proof_received=0;
	bool trial_attempted=false;
	explicit CacheSession(std::unique_ptr<SuspendedOwnedDispatcher> c,const trenvoq_ordinary_stage::Target &target,
			const owner_inventory::CandidateRows &rows):child(std::move(c)),manifest(target),signed_rows(rows) {}
	bool live() const {
		if(!child||!child->held||GetCurrentThreadId()!=owner_thread||GetTickCount64()>=expires)return false;
		const auto &h=*child->held;
		BOOL in_job=FALSE;
		const DWORD pid=GetProcessId(h.process.h);
		ULONG peer=0;
		return pid&&WaitForSingleObject(h.process.h,0)==WAIT_TIMEOUT&&
			IsProcessInJob(h.process.h,h.job.h,&in_job)&&in_job&&
			(h.ordinary_cache_server.h==INVALID_HANDLE_VALUE||
			 (GetNamedPipeClientProcessId(h.ordinary_cache_server.h,&peer)&&peer==pid));
	}
	bool call_budget() {
		operation_end=std::min<uint64_t>(expires,GetTickCount64()+10000);
		return live();
	}
	bool write_exact(const uint8_t *p,std::size_t n) {
		for(std::size_t at=0;at<n;) {
			if(!live()||GetTickCount64()>=operation_end)return false;
			const auto pipe=child->held->ordinary_cache_server.h;
			const auto amount=DWORD(std::min<std::size_t>(n-at,4096));
			DWORD wrote=0;
			if(!WriteFile(pipe,p+at,amount,&wrote,nullptr)&&GetLastError()!=ERROR_NO_DATA)return false;
			if(wrote>amount)return false;
			if(!wrote) Sleep(1);
			at+=wrote;
		}
		return true;
	}
	bool read_exact(uint8_t *p,std::size_t n) {
		for(std::size_t at=0;at<n;) {
			if(!child||GetTickCount64()>=operation_end)return false;
			const auto &h=*child->held;
			DWORD ready=0,got=0;
			if(!PeekNamedPipe(h.output.h,nullptr,0,nullptr,&ready,nullptr))return false;
			if(!ready) {
				if(!live())return false;
				Sleep(1);
				continue;
			}
			const DWORD take=DWORD(std::min<std::size_t>(n-at,ready));
			if(!ReadFile(h.output.h,p+at,take,&got,nullptr)||!got||got>take)return false;
			at+=got;
		}
		return true;
	}
	bool close_request() {
		auto &pipe=child->held->ordinary_cache_server.h;
		if(pipe==INVALID_HANDLE_VALUE||!CloseHandle(pipe))return false;
		pipe=INVALID_HANDLE_VALUE;
		return true;
	}
	bool repin_stage(const trenvoq_ordinary_stage::Leaf &leaf) {
		if(staged||!child||!child->held||!child->held->lease||!child->held->lease->held)return false;
		const auto &scope=*child->held->lease->held;
		BY_HANDLE_FILE_INFORMATION workspace{},lease{};
		if(!identify(scope.workspace,scope.path,true,workspace)||workspace.dwVolumeSerialNumber!=scope.volume||
				!private_owner_acl(scope.workspace,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)||
				!identify(scope.lease,scope.path+L"\\owner.lease",false,lease)||lease.dwVolumeSerialNumber!=scope.volume||
				!private_owner_acl(scope.lease,0)||!only_default_stream(scope.lease))return false;
		std::wstring name;
		for(char c:leaf)name+=wchar_t(c);
		const auto generations=scope.path+L"\\.tq-generations",base=generations+L"\\"+name;
		const auto absent=[](const std::wstring &path) {
			return GetFileAttributesW(path.c_str())==INVALID_FILE_ATTRIBUTES&&GetLastError()==ERROR_FILE_NOT_FOUND;
		};
		if(!absent(scope.path+L"\\active")||!absent(generations+L"\\pending.v2"))return false;
		auto candidate=std::make_unique<StagedCandidate>();
		const auto dir=[&](Pin &h,const std::wstring &path) {
			return hold_directory(h,path,scope.volume,FILE_SHARE_READ|FILE_SHARE_WRITE)&&
					private_owner_acl(h,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE);
		};
		const auto api=base+L"\\api",computer=base+L"\\computer";
		if(!dir(candidate->generations,generations)||!dir(candidate->generation,base)||
				!dir(candidate->api,api)||!dir(candidate->computer,computer))return false;
		const std::array<std::wstring,3> paths={base+L"\\AuroraFox.exe",api+L"\\install_api.ps1",computer+L"\\install_computer.ps1"};
		for(unsigned i=0;i<paths.size();++i) {
			auto &file=candidate->files[i];const auto &row=signed_rows.rows[i];
			BY_HANDLE_FILE_INFORMATION id{};
			if(GetTickCount64()>=operation_end||!row.size||pin(file,paths[i],false)!=ERROR_SUCCESS||
					!identify(file,paths[i],false,id)||id.dwVolumeSerialNumber!=scope.volume||length(id)!=row.size||
					!only_default_stream(file)||!private_owner_acl(file,0)||!matches_hex(digest(file,row.size),row.sha))return false;
			if(i==0){candidate->image=paths[0];candidate->image_id=id;}
		}
		candidate->leaf=leaf;
		const auto exact_entries=[](const std::wstring &dir,std::initializer_list<std::wstring_view> expected) {
			WIN32_FIND_DATAW entry{};
			const auto f=FindFirstFileW((dir+L"\\*").c_str(),&entry);
			if(f==INVALID_HANDLE_VALUE)return false;
			std::size_t count=0;bool correct=true;
			do {
				const std::wstring_view item(entry.cFileName);
				if(item==L"."||item==L"..")continue;
				if((entry.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)||std::find(expected.begin(),expected.end(),item)==expected.end()||
						++count>expected.size()){correct=false;break;}
			}while(FindNextFileW(f,&entry));
			const DWORD why=GetLastError();FindClose(f);
			return correct&&why==ERROR_NO_MORE_FILES&&count==expected.size();
		};
		BY_HANDLE_FILE_INFORMATION workspace_after{},lease_after{};
		if(!exact_entries(base,{L"AuroraFox.exe",L"api",L"computer"})||
				!exact_entries(api,{L"install_api.ps1"})||!exact_entries(computer,{L"install_computer.ps1"})||
				!absent(scope.path+L"\\active")||!absent(generations+L"\\pending.v2")||
				!identify(scope.workspace,scope.path,true,workspace_after)||!same_file(workspace,workspace_after)||
				!identify(scope.lease,scope.path+L"\\owner.lease",false,lease_after)||!same_file(lease,lease_after)||
				CompareFileTime(&lease.ftCreationTime,&lease_after.ftCreationTime)!=0||GetTickCount64()>=operation_end)return false;
		staged=std::move(candidate);
		return true;
	}
	bool response_eof() {
		trenvoq_ordinary_stage::Offer frame{};
		trenvoq_ordinary_stage::Leaf leaf{};
		if(!read_exact(frame.data(),frame.size())||!trenvoq_ordinary_stage::decode(frame,manifest,leaf))return false;
		const auto &h=*child->held;
		while(GetTickCount64()<operation_end) {
			DWORD ready=0;
			if(PeekNamedPipe(h.output.h,nullptr,0,nullptr,&ready,nullptr)) {
				if(ready)return false;
			} else {
				if(GetLastError()!=ERROR_BROKEN_PIPE)return false;
				DWORD status=1;
				if(WaitForSingleObject(h.process.h,0)==WAIT_OBJECT_0)
					return GetExitCodeProcess(h.process.h,&status)&&status==0&&repin_stage(leaf);
			}
			Sleep(1);
		}
		return false;
	}

	bool preserve_verified_catalog(const SignedOwnerInventoryPins &owner) {
		using namespace trenvoq_ordinary_selector;
		if(!staged||!child||!child->held||!child->held->lease||!child->held->lease->held||
				owner.retained_ordinary_approval[0]!='T'||!owner.ordinary_signed_target.valid())return false;
		const auto &scope=*child->held->lease->held;
		BY_HANDLE_FILE_INFORMATION w{},original{};
		if(!identify(scope.workspace,scope.path,true,w)||w.dwVolumeSerialNumber!=scope.volume||
				!identify(scope.lease,scope.path+L"\\owner.lease",false,original)||
				original.dwVolumeSerialNumber!=scope.volume||GetTickCount64()>=expires)return false;
		Record record{Phase::trial,owner.ordinary_signed_previous,manifest,staged->leaf};
		const FirstOrdinarySelectorWriter writer(scope.workspace,scope.lease,scope.path,w,original);
		return writer.persist_catalog(record,owner.retained_cache_control_envelopes,owner.ordinary_signed_target);
	}
	bool observe_owned_candidate(const SignedOwnerInventoryPins &owner,const OrdinaryRootRecovery *trial_reader=nullptr) {
		const bool main=trial_reader!=nullptr;
		if(main&&(trial_reader->route()!=RootRecoveryDecision::verified_previous_only||verified_probation||verified_main_trial))
			return false;
		using namespace trenvoq_ordinary_probation;
		if(verified_probation||!staged||!child||!child->held||!child->held->lease||!child->held->lease->held||
				!owner.pins||!owner.pins->held||owner.retained_ordinary_approval[0]!='T')return false;
		auto &helper=*child->held;
		auto &scope=*helper.lease->held;
		const auto deadline=std::min<uint64_t>(expires,GetTickCount64()+(main?35000u:10000u));
		const auto &source=*owner.pins->held;
		FILETIME born{},ignored1{},ignored2{},ignored3{};
		if(source.pid!=GetCurrentProcessId()||
				!GetProcessTimes(GetCurrentProcess(),&born,&ignored1,&ignored2,&ignored3)||
				CompareFileTime(&born,&source.creation)!=0)return false;
		const auto pack_time=[](const FILETIME &x){return (uint64_t(x.dwHighDateTime)<<32)|x.dwLowDateTime;};
		const auto scoped_dos=[](const std::wstring &path) {
			return path.size()>7&&path.size()<MAX_PATH&&path.rfind(LR"(\\?\)",0)==0&&
					path[5]==L':'&&path[6]==L'\\'&&path.find_first_of(L"\"\r\n")==std::wstring::npos;
		};
		const std::wstring scratch=scope.path+L"\\.tq-dispatcher-scratch";
		BY_HANDLE_FILE_INFORMATION scratch_id{};
		if(!identify(helper.scratch,scratch,true,scratch_id)||scratch_id.dwVolumeSerialNumber!=scope.volume||
				!private_owner_acl(helper.scratch,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)||
				!scoped_dos(scratch)||!scoped_dos(staged->image))return false;
		// App-owned private scratch only; no profile or live install path is
		// given to the child. Empty fixture namespace is still pinned.
		WIN32_FIND_DATAW entry{};
		const auto listing=FindFirstFileW((scratch+L"\\*").c_str(),&entry);
		if(listing!=INVALID_HANDLE_VALUE) {
			bool empty=true;
			do {
				const std::wstring_view name(entry.cFileName);
				if(name!=L"."&&name!=L".."){empty=false;break;}
			}while(FindNextFileW(listing,&entry));
			const auto status=GetLastError();FindClose(listing);
			if(!empty||status!=ERROR_NO_MORE_FILES)return false;
		} else if(GetLastError()!=ERROR_FILE_NOT_FOUND)return false;
		auto candidate_job=std::make_unique<ProbationChild>();
		auto &trial=*candidate_job;
		std::wstring pipe_name;
		if(!make_owned_ordinary_cache_server(trial.reply,pipe_name,false,false,!main,main)||pipe_name.size()<32)return false;
		const auto hex=[](auto c)->int {return c>='0'&&c<='9'?c-'0':c>='a'&&c<='f'?10+c-'a':-1;};
		Nonce nonce{};
		const auto sid=std::wstring_view(pipe_name).substr(pipe_name.size()-32);
		for(unsigned i=0;i<16;++i) {
			const auto x=hex(sid[i*2]),y=hex(sid[i*2+1]);
			if(x<0||y<0)return false;
			nonce[i]=uint8_t(x*16+y);
		}
		Locator locator{};
		if(!(main?main_route(nonce,locator):route(nonce,locator)))return false;
		Pin inherited_input,read_end,output;
		if(!CreatePipe(&read_end.h,&trial.input.h,nullptr,4096)||
				!DuplicateHandle(GetCurrentProcess(),read_end.h,GetCurrentProcess(),&inherited_input.h,0,TRUE,DUPLICATE_SAME_ACCESS))return false;
		SECURITY_ATTRIBUTES inheritable{sizeof(SECURITY_ATTRIBUTES),nullptr,TRUE};
		output.h=CreateFileW(L"NUL",GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,&inheritable,OPEN_EXISTING,0,nullptr);
		DWORD out_flags=0, in_flags=0;
		if(output.h==INVALID_HANDLE_VALUE||GetFileType(output.h)!=FILE_TYPE_CHAR||
				!GetHandleInformation(output.h,&out_flags)||!(out_flags&HANDLE_FLAG_INHERIT)||
				!GetHandleInformation(inherited_input.h,&in_flags)||!(in_flags&HANDLE_FLAG_INHERIT))return false;
		DWORD sent=0;
		if(!WriteFile(trial.input.h,locator.data(),DWORD(locator.size()),&sent,nullptr)||sent!=locator.size())return false;
		CloseHandle(trial.input.h);trial.input.h=INVALID_HANDLE_VALUE;
		trial.job.h=CreateJobObjectW(nullptr,nullptr);
		if(!trial.job.h){trial.job.h=INVALID_HANDLE_VALUE;return false;}
		JOBOBJECT_EXTENDED_LIMIT_INFORMATION options{};
		options.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE|JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
		options.BasicLimitInformation.ActiveProcessLimit=1;
		if(!SetInformationJobObject(trial.job.h,JobObjectExtendedLimitInformation,&options,sizeof(options)))return false;
		const std::array<HANDLE,2> inherit={inherited_input.h,output.h};
		SIZE_T bytes=0;
		InitializeProcThreadAttributeList(nullptr,2,0,&bytes);
		if(!bytes||bytes>65536)return false;
		std::vector<ULONG_PTR> buffer((bytes+sizeof(ULONG_PTR)-1)/sizeof(ULONG_PTR));
		auto *attrs=reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer.data());
		if(!InitializeProcThreadAttributeList(attrs,2,0,&bytes))return false;
		struct AttrGuard {LPPROC_THREAD_ATTRIBUTE_LIST p;~AttrGuard(){DeleteProcThreadAttributeList(p);}} guard{attrs};
		constexpr DWORD_PTR job_list=0x0002000du;
		auto handles=inherit;
		if(!UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,handles.data(),sizeof(handles),nullptr,nullptr)||
				!UpdateProcThreadAttribute(attrs,0,job_list,&trial.job.h,sizeof(HANDLE),nullptr,nullptr))return false;
		const auto executable=staged->image.substr(4), isolated=scratch.substr(4);
		std::array<wchar_t,1024> windows{};
		const UINT count=GetWindowsDirectoryW(windows.data(),UINT(windows.size()));
		if(count<4||count>=windows.size()||windows[1]!=L':'||windows[2]!=L'\\')return false;
		const std::wstring system(windows.data(),count);
		if(system.find_first_of(L"\"\r\n")!=std::wstring::npos)return false;
		std::wstring env;
		const auto put_env=[&](std::wstring_view key,const std::wstring &value){env.append(key);env+=value;env+=L'\0';};
		put_env(L"APPDATA=",isolated);put_env(L"LOCALAPPDATA=",isolated);put_env(L"PATH=",system+L"\\System32");
		put_env(L"SystemRoot=",system);put_env(L"TEMP=",isolated);put_env(L"TMP=",isolated);
		put_env(L"USERPROFILE=",isolated);put_env(L"WINDIR=",system);env+=L'\0';
		std::wstring command=L"\""+executable+L"\" --headless --disable-crash-handler";
		STARTUPINFOEXW si{};si.StartupInfo.cb=sizeof(si);si.StartupInfo.dwFlags=STARTF_USESTDHANDLES;
		si.StartupInfo.hStdInput=inherited_input.h;si.StartupInfo.hStdOutput=output.h;
		si.StartupInfo.hStdError=output.h;si.lpAttributeList=attrs;
		PROCESS_INFORMATION created{};
		if(GetTickCount64()>=deadline||!CreateProcessW(executable.c_str(),command.data(),nullptr,nullptr,TRUE,
				CREATE_SUSPENDED|EXTENDED_STARTUPINFO_PRESENT|CREATE_NO_WINDOW|CREATE_UNICODE_ENVIRONMENT,
				env.data(),isolated.c_str(),&si.StartupInfo,&created))return false;
		trial.process.h=created.hProcess;trial.thread.h=created.hThread;trial.pid=created.dwProcessId;
		if(!trial.pid||GetProcessIdOfThread(trial.thread.h)!=trial.pid||
				!GetProcessTimes(trial.process.h,&trial.birth,&ignored1,&ignored2,&ignored3)||!pack_time(trial.birth))return false;
		const auto live_trial=[&]() {
			BOOL l=FALSE,h=TRUE;FILETIME birth{},ended{},kern{},usr{};
			return GetTickCount64()<deadline&&GetProcessId(trial.process.h)==trial.pid&&
					WaitForSingleObject(trial.process.h,0)==WAIT_TIMEOUT&&
					IsProcessInJob(trial.process.h,trial.job.h,&l)&&l&&
					IsProcessInJob(trial.process.h,helper.job.h,&h)&&!h&&
					GetProcessTimes(trial.process.h,&birth,&ended,&kern,&usr)&&CompareFileTime(&birth,&trial.birth)==0;
		};
		const auto mapped_exact=[&]() {
			std::array<wchar_t,32768> queried{};DWORD cap=DWORD(queried.size());
			if(!live_trial()||!QueryFullProcessImageNameW(trial.process.h,0,queried.data(),&cap)||!cap||cap>=queried.size())return false;
			std::wstring mapped(queried.data(),cap);
			if(mapped.rfind(LR"(\\?\)",0)!=0)mapped=LR"(\\?\)"+mapped;
			BY_HANDLE_FILE_INFORMATION observed{},current{},lease_id{};
			Pin held;
			return mapped==staged->image&&pin(held,mapped,false)==ERROR_SUCCESS&&identify(held,mapped,false,observed)&&
					identify(staged->files[0],mapped,false,current)&&same_file(observed,current)&&same_file(current,staged->image_id)&&
					length(observed)==signed_rows.rows[0].size&&only_default_stream(held)&&private_owner_acl(held,0)&&
					identify(scope.lease,scope.path+L"\\owner.lease",false,lease_id)&&private_owner_acl(scope.lease,0);
		};
		HANDLE child_original=nullptr;
		if(!mapped_exact())return false;
		if(main) {
			// Duplicate only the exact already-held original FILE_OBJECT.
			// The same still-live child receives it before any child code.
			if(!DuplicateHandle(GetCurrentProcess(),scope.lease.h,trial.process.h,&child_original,0,FALSE,DUPLICATE_SAME_ACCESS)||
					!child_original||!mapped_exact())return false;
		}
		if(ResumeThread(trial.thread.h)!=1)return false;
		const auto peer_is_trial=[&]() {
			ULONG actual=0;
			return live_trial()&&GetNamedPipeClientProcessId(trial.reply.h,&actual)&&actual==trial.pid;
		};
		while(!peer_is_trial()) {
			if(!live_trial())return false;
			ULONG actual=0;
			if(GetNamedPipeClientProcessId(trial.reply.h,&actual)&&actual!=trial.pid)return false;
			if(!ConnectNamedPipe(trial.reply.h,nullptr)) {
				const auto why=GetLastError();
				if(why!=ERROR_PIPE_CONNECTED&&why!=ERROR_PIPE_LISTENING)return false;
			}
			if(!peer_is_trial())Sleep(1);
		}
		const auto copy=[&](const uint8_t *input,uint8_t *output,std::size_t n) {
			for(std::size_t at=0;at<n;) {
				if(!peer_is_trial())return false;
				DWORD taken=0,amount=DWORD(std::min<std::size_t>(n-at,4096));
				const BOOL ok=input?WriteFile(trial.reply.h,input+at,amount,&taken,nullptr):
					ReadFile(trial.reply.h,output+at,amount,&taken,nullptr);
				if(!ok&&GetLastError()!=ERROR_NO_DATA)return false;
				if(taken>amount)return false;
				at+=taken;
				if(!taken)Sleep(1);
			}
			return true;
		};
		const auto &docs=owner.retained_cache_control_envelopes;
		const Identity expected{trial.pid,pack_time(trial.birth)};
		Challenge frame{};
		const Identity anchor{source.pid,pack_time(source.creation)};
		const std::array<uint32_t,3> lengths={uint32_t(docs[0].size()),uint32_t(docs[2].size()),uint32_t(docs[4].size())};
		if(!(main?main_challenge(nonce,anchor,expected,staged->leaf,lengths,2,
						uint64_t(reinterpret_cast<ULONG_PTR>(child_original)),frame):
				challenge(nonce,anchor,expected,staged->leaf,lengths,frame))||
				!copy(frame.data(),nullptr,frame.size()))return false;
		for(unsigned i=0;i<docs.size();++i)
			if((i%2==1&&docs[i].size()!=512)||!copy(docs[i].ptr(),nullptr,docs[i].size()))return false;
		Receipt receipt{};
		Digest image{};
		const auto &row=signed_rows.rows[0];
		if(row.sha.size()!=64)return false;
		for(unsigned i=0;i<32;++i) {
			const auto x=hex(row.sha[2*i]),y=hex(row.sha[2*i+1]);
			if(x<0||y<0)return false;
			image[i]=uint8_t(x*16+y);
		}
		DWORD trailing=0;
		// The receipt is explicitly probation-only. It grants no startup
		// state, durable journal, private profile, activation or pointer.
		if(!copy(nullptr,receipt.data(),receipt.size()))return false;
		if(main) {
			trenvoq_ordinary_main_health::Wire exact{};
			if(!trenvoq_ordinary_main_health::encode(exact,frame,signed_rows.manifest,row.sha,row.size)||receipt!=exact)return false;
		} else if(!matches(receipt,nonce,expected,manifest,image,row.size,staged->leaf))return false;
		if(!peer_is_trial()||!mapped_exact()||!PeekNamedPipe(trial.reply.h,nullptr,0,nullptr,&trailing,nullptr)||trailing!=0)
			return false;
		if(main)verified_main_trial=std::move(candidate_job);
		else {
			proof_received=GetTickCount64();
			verified_probation=std::move(candidate_job);
		}
		return true;
	}

	enum class TrialPreparation { unchanged, trial_read_back, unclear_hold };
	// Private state transition for the eventual normal committed launcher.
	// Current normal cache Close does NOT invoke it: no committed-launch
	// receipt producer/rollback controller is registered yet.
	TrialPreparation write_and_read_back_trial(const SignedOwnerInventoryPins &owner,
			std::unique_ptr<OrdinaryRootRecovery> &reader) {
		using namespace trenvoq_ordinary_selector;
		reader.reset();
		if(trial_attempted||!verified_probation||!staged||!child||!child->held||
				!child->held->lease||!child->held->lease->held)return TrialPreparation::unchanged;
		trial_attempted=true;
		const auto &scope=*child->held->lease->held;
		const auto &trial=*verified_probation;
		const auto still_proven=[&]() {
			ULONG peer=0;
			BOOL same_job=FALSE,helper_job=TRUE;
			FILETIME birth{},ended{},kern{},usr{};
			return GetTickCount64()-proof_received<2500&&GetProcessId(trial.process.h)==trial.pid&&
					WaitForSingleObject(trial.process.h,0)==WAIT_TIMEOUT&&
					GetNamedPipeClientProcessId(trial.reply.h,&peer)&&peer==trial.pid&&
					IsProcessInJob(trial.process.h,trial.job.h,&same_job)&&same_job&&
					IsProcessInJob(trial.process.h,child->held->job.h,&helper_job)&&!helper_job&&
					GetProcessTimes(trial.process.h,&birth,&ended,&kern,&usr)&&CompareFileTime(&birth,&trial.birth)==0;
		};
		BY_HANDLE_FILE_INFORMATION w{},original{},live_image{};
		if(!still_proven()||!identify(scope.workspace,scope.path,true,w)||w.dwVolumeSerialNumber!=scope.volume||
				!identify(scope.lease,scope.path+L"\\owner.lease",false,original)||
				original.dwVolumeSerialNumber!=scope.volume||!identify(staged->files[0],staged->image,false,live_image)||
				!same_file(staged->image_id,live_image)||!still_proven())return TrialPreparation::unchanged;
		const Record reserved{Phase::trial,owner.ordinary_signed_previous,manifest,staged->leaf};
		const FirstOrdinarySelectorWriter writer(scope.workspace,scope.lease,scope.path,w,original);
		const auto result=writer.begin_first_trial(reserved);
		if(result==FirstSelectorPublication::refused)return TrialPreparation::unchanged;
		if(result==FirstSelectorPublication::verified&&still_proven()) {
			reader=OrdinaryRootRecovery::read_first_under_original_lease(*child->held->lease);
			if(reader&&reader->route()==RootRecoveryDecision::verified_previous_only&&still_proven())
				return TrialPreparation::trial_read_back;
		}
		reader.reset(); // Release the reader file pin before an exact restore.
		// If publication succeeded but verification/owner was lost, remove
		// only the exact trial we just made; never reset unrelated state.
		return writer.restore_first_root(reserved)?TrialPreparation::unchanged:TrialPreparation::unclear_hold;
	}

	// Complete first-transition trial against genuine scratch Main health.
	// Not called by the normal product while verified startup/recovery and
	// committed-user launch are unqualified. Never enable via script.
	enum class FirstApply { unchanged, known_good, recovery_hold };
	FirstApply verify_first_main_and_promote(const SignedOwnerInventoryPins &owner) {
		using namespace trenvoq_ordinary_selector;
		std::unique_ptr<OrdinaryRootRecovery> observed;
		const auto state=write_and_read_back_trial(owner,observed);
		if(state==TrialPreparation::unchanged)return FirstApply::unchanged;
		if(state!=TrialPreparation::trial_read_back)return FirstApply::recovery_hold;
		verified_probation.reset(); // Main must be a different owned PID/Job.
		const bool live_health=observe_owned_candidate(owner,observed.get());
		observed.reset(); // Do not retain active old snapshot open across replacement.
		const auto &scope=*child->held->lease->held;
		BY_HANDLE_FILE_INFORMATION w{},original{};
		if(!identify(scope.workspace,scope.path,true,w)||!identify(scope.lease,scope.path+LR"(\owner.lease)",false,original))
			return FirstApply::recovery_hold;
		const FirstOrdinarySelectorWriter writer(scope.workspace,scope.lease,scope.path,w,original);
		const Record reserved{Phase::trial,owner.ordinary_signed_previous,manifest,staged->leaf};
		if(live_health&&verified_main_trial) {
			const auto &main=*verified_main_trial;
			if(ordinary_owned_main_peer_live(main.process.h,main.job.h,main.reply.h,main.pid,main.birth)) {
				const auto result=writer.promote_first_trial_after_main(reserved);
				if(result==FirstSelectorPublication::verified) {
					const auto readback=OrdinaryRootRecovery::read_first_under_original_lease(*child->held->lease);
					if(readback&&readback->route()==RootRecoveryDecision::verified_candidate_for_launcher)
						return FirstApply::known_good;
					return FirstApply::recovery_hold;
				}
				if(result==FirstSelectorPublication::uncertain)return FirstApply::recovery_hold;
			}
		}
		verified_main_trial.reset();
		return writer.restore_first_root(reserved)?FirstApply::unchanged:FirstApply::recovery_hold;
	}

	void abort() { child.reset(); }
	bool begin(const PackedByteArray &raw,const PackedByteArray &sig) {
		const uint8_t start[]={'T','Q','C','S'};
		trenvoq_retained_cache_wire::Nonce nonce{};
		if(client||!call_budget()||!write_exact(start,sizeof(start))||!read_exact(nonce.data(),nonce.size())||!live())return false;
		client=std::make_unique<Client>(*this,nonce);
		return client->begin(raw.ptr(),raw.size(),sig.ptr(),sig.size());
	}
};

SignedOwnerInventoryPins::SignedOwnerInventoryPins(std::unique_ptr<ParentPins> p_pins,const String &p_sha,uint32_t p_size,
		std::vector<uint8_t> p_request):pins(std::move(p_pins)), helper_sha(p_sha), helper_size(p_size),
		signed_request(std::move(p_request)) {}
SignedOwnerInventoryPins::~SignedOwnerInventoryPins() = default;
std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::confirm_ordinary_offer_custody(
		const PackedByteArray &bridge,const PackedByteArray &bridge_sig,
		const PackedByteArray &target,const PackedByteArray &target_sig,
		const PackedByteArray &bundle,const PackedByteArray &bundle_sig,const String &checked_latest) {
	// Script cannot supply a confirmation bit, path, process or handle.
	// A second UI action cannot enter while an earlier offer is pending.
	static std::atomic_flag busy=ATOMIC_FLAG_INIT;
	if(busy.test_and_set())return {};
	struct ClearBusy {std::atomic_flag &flag;~ClearBusy(){flag.clear();}} busy_guard{busy};
	const DWORD self=GetCurrentProcessId();
	const HWND parent=GetForegroundWindow();
	DWORD owner_pid=0;
	if(!parent||!GetWindowThreadProcessId(parent,&owner_pid)||owner_pid!=self)return {};
	auto verified=prepare_ordinary_owner_from_signed_offer(bridge,bridge_sig,target,target_sig,bundle,bundle_sig,checked_latest);
	if(!verified||verified->retained_ordinary_approval[0]!='T'||GetForegroundWindow()!=parent)return {};
	// These exact signed bytes/owner pins are retained behind the dialog.
	// Nothing re-reads script input after prompting or authorizes activation.
	const uint64_t deadline=GetTickCount64()+30000;
	const auto version=checked_latest.ascii();
	const std::wstring name(version.get_data(),version.get_data()+version.length());
	const std::wstring prompt=L"Подписанный пакет TRENVOQ AI "+name+
			L". Разрешить проверку защищённого обновления? Приложение и данные не будут заменены.";
	if(MessageBoxW(parent,prompt.c_str(),L"TRENVOQ AI",MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2)!=IDYES||
			GetTickCount64()>=deadline||!GetWindowThreadProcessId(parent,&owner_pid)||owner_pid!=self)return {};
	const auto now=GetTickCount64();
	if(now>=deadline||deadline-now<1000)return {};
	auto child=verified->begin_retained_cache_custody_once(unsigned(std::min<uint64_t>(10000,deadline-now)));
	if(!child)return {};
	verified->ordinary_checked_latest=checked_latest;
	verified->ordinary_cache=std::make_unique<CacheSession>(std::move(child),verified->retained_cache_manifest,verified->ordinary_candidate_rows);
	return verified;
}

bool SignedOwnerInventoryPins::ordinary_session_live() const { return ordinary_cache&&ordinary_cache->live(); }

bool SignedOwnerInventoryPins::begin_managed_cache(const PackedByteArray &raw,const PackedByteArray &sig,
		const String &manifest,const String &latest) {
	const auto &approved_raw=retained_cache_control_envelopes[2];
	const auto &approved_sig=retained_cache_control_envelopes[3];
	if(!ordinary_cache||latest!=ordinary_checked_latest||
			manifest!=String::hex_encode_buffer(retained_cache_manifest.data(),retained_cache_manifest.size())||
			raw.size()!=approved_raw.size()||sig.size()!=approved_sig.size()||
			memcmp(raw.ptr(),approved_raw.ptr(),raw.size())||memcmp(sig.ptr(),approved_sig.ptr(),sig.size())||
			!ordinary_cache->begin(approved_raw,approved_sig)) {
		ordinary_cache.reset();
		return false;
	}
	return true;
}
int64_t SignedOwnerInventoryPins::managed_part_offset(const String &digest,int64_t index) {
	int64_t result=-1;
	const auto sha=digest.ascii();
	if(digest.length()==64&&index>=0&&index<=255&&ordinary_cache&&ordinary_cache->client&&ordinary_cache->call_budget()&&
			ordinary_cache->client->offset(std::string_view(sha.get_data(),sha.length()),int(index),result))return result;
	ordinary_cache.reset();
	return -1;
}
bool SignedOwnerInventoryPins::append_managed_part(const String &digest,int64_t index,int64_t offset,const PackedByteArray &bytes) {
	const auto sha=digest.ascii();
	if(digest.length()==64&&index>=0&&index<=255&&ordinary_cache&&ordinary_cache->client&&ordinary_cache->call_budget()&&
			ordinary_cache->client->append(std::string_view(sha.get_data(),sha.length()),int(index),offset,bytes.ptr(),bytes.size()))return true;
	ordinary_cache.reset();
	return false;
}
bool SignedOwnerInventoryPins::finish_managed_part(const String &digest,int64_t index) {
	const auto sha=digest.ascii();
	if(digest.length()==64&&index>=0&&index<=255&&ordinary_cache&&ordinary_cache->client&&ordinary_cache->call_budget()&&
			ordinary_cache->client->finish(std::string_view(sha.get_data(),sha.length()),int(index)))return true;
	ordinary_cache.reset();
	return false;
}
bool SignedOwnerInventoryPins::close_managed_cache(bool complete) {
	const bool staged_ok=ordinary_cache&&ordinary_cache->client&&ordinary_cache->call_budget()&&ordinary_cache->client->close(complete);
	const bool probation=staged_ok&&ordinary_cache->preserve_verified_catalog(*this)&&
			ordinary_cache->observe_owned_candidate(*this);
	ordinary_cache.reset();
	return probation;
}

#ifdef TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::exercise_retained_cache_bootstrap_for_fixture(unsigned deadline_ms) {
	return begin_retained_cache_custody_once(deadline_ms);
}
#endif

#undef TQ_LAUNCH_GATE
#undef TQ_LAUNCH_GATE_IMPL

#include "ordinary_candidate_probation.inc"
#include "ordinary_core_asset_pins.inc"
#include "ordinary_committed_main_health.inc"
#include "ordinary_committed_restart_supervisor.inc"

#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
bool SignedOwnerInventoryPins::repin_review_candidate_offer(SuspendedOwnedDispatcher &child,
		const trenvoq_owned_candidate::Offer &offer,const trenvoq_owned_candidate::Hash &session_nonce) const {
	if(!pins||!pins->held||pins->held->pid!=GetCurrentProcessId()||!child.held||
			child.held->review_issuer!=this||!child.held->review_original_sent.load()||
			!child.held->lease||!child.held->lease->held||child.held->review_offer_used.exchange(true))return false;
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_1");
	auto &owned=*child.held;
	const auto &scope=*owned.lease->held;
	BOOL in_job=FALSE;
	FILETIME birth{}, exit{}, kernel{}, user{};
	if(!IsProcessInJob(owned.process.h,owned.job.h,&in_job)||!in_job||
			WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT||
			!GetProcessTimes(owned.process.h,&birth,&exit,&kernel,&user)||CompareFileTime(&birth,&owned.creation)!=0)return false;
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_2");
	BY_HANDLE_FILE_INFORMATION lease{}, workspace{};
	if(!identify(scope.lease,scope.path+L"\\owner.lease",false,lease)||lease.dwVolumeSerialNumber!=scope.volume||
			!identify(scope.workspace,scope.path,true,workspace)||workspace.dwVolumeSerialNumber!=scope.volume||
			!private_owner_acl(scope.lease,0)||!only_default_stream(scope.lease)||
			!private_owner_acl(scope.workspace,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE))return false;
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_3");
	trenvoq_owned_candidate::Claim claim;
	if(!trenvoq_owned_candidate::decode(offer,claim)||
			!trenvoq_owned_candidate::bound_to(claim,{lease.dwVolumeSerialNumber,lease.nFileIndexHigh,lease.nFileIndexLow},
				session_nonce,review_signed_rows.manifest))return false;
	std::wstring name=L"generation-";
	for(char c:claim.sequence)name+=wchar_t(c);
	const std::wstring generations=scope.path+L"\\.tq-generations",base=generations+L"\\"+name;
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_4");
	const auto missing=[](const std::wstring &p) {
		return GetFileAttributesW(p.c_str())==INVALID_FILE_ATTRIBUTES && GetLastError()==ERROR_FILE_NOT_FOUND;
	};
	if(!missing(scope.path+L"\\active")||!missing(generations+L"\\pending.v2"))return false;
	auto fixed=std::unique_ptr<SuspendedOwnedDispatcher::Impl::ReviewCandidatePins>(new(std::nothrow)
			SuspendedOwnedDispatcher::Impl::ReviewCandidatePins);
	if(!fixed)return false;
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_5");
	const auto anchored=[&](Pin &dir,const std::wstring &path) {
		return hold_directory(dir,path,scope.volume,FILE_SHARE_READ|FILE_SHARE_WRITE)&&
				private_owner_acl(dir,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE);
	};
	std::array<std::wstring,3> exact_paths={base+L"\\AuroraFox.exe",base+L"\\api\\install_api.ps1",
			base+L"\\computer\\install_computer.ps1"};
	if(!anchored(fixed->generations,generations)||!anchored(fixed->generation,base)||
			!anchored(fixed->api,base+L"\\api")||!anchored(fixed->computer,base+L"\\computer"))return false;
	const auto exact_entries=[](const std::wstring &dir,std::initializer_list<std::wstring_view> expected) {
		WIN32_FIND_DATAW entry{};
		const auto f=FindFirstFileW((dir+L"\\*").c_str(),&entry);
		if(f==INVALID_HANDLE_VALUE)return false;
		std::size_t count=0;bool good=true;
		do {
			const std::wstring_view item(entry.cFileName);
			if(item==L"."||item==L"..")continue;
			if((entry.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)||std::find(expected.begin(),expected.end(),item)==expected.end()||
					++count>expected.size()){good=false;break;}
		}while(FindNextFileW(f,&entry));
		const DWORD why=GetLastError();FindClose(f);
		return good&&why==ERROR_NO_MORE_FILES&&count==expected.size();
	};
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_6");
	for(std::size_t i=0;i<exact_paths.size();++i) {
		auto &file=fixed->files[i];const auto &expected=review_signed_rows.rows[i];
		BY_HANDLE_FILE_INFORMATION id{};
		if(!expected.size||pin(file,exact_paths[i],false)!=ERROR_SUCCESS||!identify(file,exact_paths[i],false,id)||
				id.dwVolumeSerialNumber!=scope.volume||length(id)!=expected.size||!only_default_stream(file)||
				!private_owner_acl(file,0)||!matches_hex(digest(file,expected.size),expected.sha))return false;
		if(i==0){fixed->image_path=exact_paths[i];fixed->image_id=id;}
	}
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_7");
	if(!exact_entries(base,{L"AuroraFox.exe",L"api",L"computer"})||
			!exact_entries(base+L"\\api",{L"install_api.ps1"})||
			!exact_entries(base+L"\\computer",{L"install_computer.ps1"})||
			!missing(scope.path+L"\\active")||!missing(generations+L"\\pending.v2"))return false;
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_8");
	BY_HANDLE_FILE_INFORMATION lease_now{}, ws_now{};
	if(!identify(scope.lease,scope.path+L"\\owner.lease",false,lease_now)||!same_file(lease,lease_now)||
			CompareFileTime(&lease.ftCreationTime,&lease_now.ftCreationTime)!=0||
			!identify(scope.workspace,scope.path,true,ws_now)||!same_file(workspace,ws_now)||
			WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT)return false;
	fixed->stage_nonce=session_nonce;
	owned.review_candidate=std::move(fixed);
	// The separate one-PID candidate Job may consume this still-held native
	// state in a later operation, after PE/runtime gate. No Resume/commit here.
	print_line("TRENVOQ_REVIEW_TRACE repin_review_candidate_offer_9");
	return true;
}

namespace {
bool make_review_candidate_server(Pin &out,std::array<uint8_t,36> &locator) {
	Ref<Crypto> crypto=Crypto::create();
	if(crypto.is_null())return false;
	const auto entropy=crypto->generate_random_bytes(16);
	if(entropy.size()!=16)return false;
	const auto suffix=trenvoq_fixture_main_ticket::hex_wire(entropy.ptr(),entropy.size());
	std::wstring name=L"\\\\.\\pipe\\trenvoq-owned-candidate-review-";
	for(char v:suffix)name+=wchar_t(v);
	HANDLE token=nullptr;
	if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token)||!token)return false;
	Pin process_token;process_token.h=token;
	alignas(TOKEN_USER) unsigned char storage[4096]{};
	DWORD bytes=0;
	if(!GetTokenInformation(process_token.h,TokenUser,storage,sizeof(storage),&bytes))return false;
	const auto *user=reinterpret_cast<const TOKEN_USER *>(storage);
	wchar_t *sid=nullptr;
	if(!ConvertSidToStringSidW(user->User.Sid,&sid)||!sid)return false;
	const auto release_sid=std::unique_ptr<wchar_t,decltype(&LocalFree)>(sid,LocalFree);
	std::wstring sddl=L"O:";sddl+=sid;sddl+=L"D:P(A;;FA;;;SY)(A;;FA;;;";sddl+=sid;sddl+=L")";
	PSECURITY_DESCRIPTOR descriptor=nullptr;
	if(!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(),SDDL_REVISION_1,&descriptor,nullptr))return false;
	const auto release_descriptor=std::unique_ptr<void,decltype(&LocalFree)>(descriptor,LocalFree);
	SECURITY_ATTRIBUTES attrs{};attrs.nLength=sizeof(attrs);attrs.lpSecurityDescriptor=descriptor;
	out.h=CreateNamedPipeW(name.c_str(),PIPE_ACCESS_DUPLEX|FILE_FLAG_FIRST_PIPE_INSTANCE,
			PIPE_TYPE_MESSAGE|PIPE_READMODE_MESSAGE|PIPE_REJECT_REMOTE_CLIENTS,1,65536,65536,0,&attrs);
	if(out.h==INVALID_HANDLE_VALUE)return false;
	DWORD inherit=0;
	if(!GetHandleInformation(out.h,&inherit)||(inherit&HANDLE_FLAG_INHERIT))return false;
	std::memcpy(locator.data(),"TQMN",4);std::memcpy(locator.data()+4,suffix.data(),suffix.size());
	return true;
}
}

bool SignedOwnerInventoryPins::prepare_review_main_job_suspended(SuspendedOwnedDispatcher &child,
		const PackedByteArray &ticket_raw,const PackedByteArray &ticket_signature) {
	if(!pins||!pins->held||pins->held->pid!=GetCurrentProcessId()||!child.held||
			child.held->review_issuer!=this||!child.held->review_candidate||!child.held->lease||
			!child.held->lease->held||child.held->review_main_created.exchange(true)||
			ticket_raw.size()<2||ticket_raw.size()>1024||ticket_signature.size()!=512||
			!trenvoq_release_trust::verify_detached_signature(ticket_raw,ticket_signature))return false;
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_1");
	auto &owned=*child.held;
	const auto &source=*pins->held;
	auto &candidate=*owned.review_candidate;
	const auto &scope=*owned.lease->held;
	if(WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT)return false;
	const auto old_sha=digest(source.image,length(source.image_id)).ascii();
	const auto &want=review_signed_rows.rows[0];
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_2");
	BY_HANDLE_FILE_INFORMATION known{};
	if(!identify(candidate.files[0],candidate.image_path,false,known)||!same_file(known,candidate.image_id)||
			length(known)!=want.size||!matches_hex(digest(candidate.files[0],want.size),want.sha))return false;
	auto next=std::unique_ptr<SuspendedOwnedDispatcher::Impl::ReviewMainChild>(new(std::nothrow)
			SuspendedOwnedDispatcher::Impl::ReviewMainChild);
	if(!next||!trenvoq_fixture_main_ticket::parse_after_independent_fixture_signature(
			std::string_view(reinterpret_cast<const char*>(ticket_raw.ptr()),ticket_raw.size()),
			std::string_view(old_sha.get_data(),old_sha.length()),want.sha,review_signed_rows.manifest,next->ticket)||
			next->ticket.nonce!=trenvoq_fixture_main_ticket::hex_wire(candidate.stage_nonce.data(),candidate.stage_nonce.size()))return false;
	std::array<uint8_t,36> locator{};
	if(!make_review_candidate_server(next->local_ready_server,locator))return false;
	next->detached_ticket=ticket_raw;next->detached_signature=ticket_signature;
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_3");
	std::wstring scratch=scope.path+L"\\tq-review-main-";
	for(const auto c:next->ticket.nonce.substr(0,32))scratch+=wchar_t(c);
	if(!hold_directory(next->scratch,scratch,scope.volume)||
			!private_owner_acl(next->scratch,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE))return false;
	WIN32_FIND_DATAW entry{};
	const auto listing=FindFirstFileW((scratch+L"\\*").c_str(),&entry);
	if(listing!=INVALID_HANDLE_VALUE) {
		bool good=true;
		do {const std::wstring_view name(entry.cFileName);
			if(name!=L"."&&name!=L".."){good=false;break;}
		}while(FindNextFileW(listing,&entry));
		const DWORD why=GetLastError();FindClose(listing);
		if(!good||why!=ERROR_NO_MORE_FILES)return false;
	} else if(GetLastError()!=ERROR_FILE_NOT_FOUND)return false;
	std::array<wchar_t,1024> windows{};
	const UINT count=GetWindowsDirectoryW(windows.data(),UINT(windows.size()));
	if(count<4||count>=windows.size()||windows[1]!=L':'||windows[2]!=L'\\')return false;
	const std::wstring system(windows.data(),count);
	if(candidate.image_path.find_first_of(L"\"\r\n")!=std::wstring::npos||
			scratch.find_first_of(L"\"\r\n")!=std::wstring::npos)return false;
	std::wstring env;
	const auto add=[&](std::wstring_view key,const std::wstring &value){env.append(key);env+=value;env+=L'\0';};
	// Godot records the module path for embedded-PCK discovery. The
	// same held objects have ordinary DOS paths below MAX_PATH; forbid any
	// alternate root while keeping all later identity checks in place.
	const auto short_dos=[](const std::wstring &canonical){
		return canonical.size()>7&&canonical.size()<MAX_PATH&&
				canonical.rfind(L"\\\\?\\",0)==0&&canonical[5]==L':'&&canonical[6]==L'\\'&&
				canonical.find_first_of(L"\"\r\n")==std::wstring::npos;
	};
	if(!short_dos(scratch)||!short_dos(candidate.image_path))return false;
	const auto profile_dos=scratch.substr(4);
	const auto candidate_dos=candidate.image_path.substr(4);
	const auto engine_log=profile_dos+L"\\tq-candidate-engine.log";
	add(L"APPDATA=",profile_dos);add(L"LOCALAPPDATA=",profile_dos);add(L"PATH=",system+L"\\System32");
	add(L"SystemRoot=",system);add(L"TEMP=",profile_dos);add(L"TMP=",profile_dos);
	add(L"TRENVOQ_OWNED_REVIEW_CHILD_TRACE=",L"1");
	add(L"USERPROFILE=",profile_dos);add(L"WINDIR=",system);env+=L'\0';
	// Secure export templates reject --main-pack and positional scenes.
	// The independently inspected embedded pack fixes Boot as both entries.
	std::wstring cmd=L"\""+candidate_dos+L"\" --headless --disable-crash-handler --log-file \""+engine_log+L"\"";
	next->engine_log=L"\\\\?\\"+engine_log;
	next->job.h=CreateJobObjectW(nullptr,nullptr);
	if(!next->job.h){next->job.h=INVALID_HANDLE_VALUE;return false;}
	JOBOBJECT_EXTENDED_LIMIT_INFORMATION options{};
	options.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE|JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
	options.BasicLimitInformation.ActiveProcessLimit=1;
	if(!SetInformationJobObject(next->job.h,JobObjectExtendedLimitInformation,&options,sizeof(options)))return false;
	Pin ci,co,ce;
	const auto pipe=[](Pin &parent,Pin &candidate,bool child_reads) {
		Pin endpoint;
		Pin &r=child_reads?endpoint:parent;Pin &w=child_reads?parent:endpoint;
		if(!CreatePipe(&r.h,&w.h,nullptr,4096)||
				!DuplicateHandle(GetCurrentProcess(),endpoint.h,GetCurrentProcess(),&candidate.h,0,TRUE,DUPLICATE_SAME_ACCESS))return false;
		DWORD original=0,inherits=0;
		return GetHandleInformation(parent.h,&original)&&!(original&HANDLE_FLAG_INHERIT)&&
				GetHandleInformation(candidate.h,&inherits)&&(inherits&HANDLE_FLAG_INHERIT);
	};
	if(!pipe(next->input,ci,true)||!pipe(next->output,co,false)||!pipe(next->error,ce,false))return false;
	std::array<HANDLE,3> inherited={ci.h,co.h,ce.h};
	SIZE_T bytes=0;
	InitializeProcThreadAttributeList(nullptr,2,0,&bytes);
	if(!bytes||bytes>65536)return false;
	std::vector<ULONG_PTR> buffer((bytes+sizeof(ULONG_PTR)-1)/sizeof(ULONG_PTR));
	auto *attrs=reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer.data());
	if(!InitializeProcThreadAttributeList(attrs,2,0,&bytes))return false;
	struct Guard {LPPROC_THREAD_ATTRIBUTE_LIST a;~Guard(){DeleteProcThreadAttributeList(a);}} guard{attrs};
	constexpr DWORD_PTR job_list=0x0002000du;
	if(!UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,inherited.data(),sizeof(inherited),nullptr,nullptr)||
			!UpdateProcThreadAttribute(attrs,0,job_list,&next->job.h,sizeof(HANDLE),nullptr,nullptr))return false;
	STARTUPINFOEXW si{};si.StartupInfo.cb=sizeof(si);si.StartupInfo.dwFlags=STARTF_USESTDHANDLES;
	si.StartupInfo.hStdInput=ci.h;si.StartupInfo.hStdOutput=co.h;si.StartupInfo.hStdError=ce.h;si.lpAttributeList=attrs;
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_4");
	PROCESS_INFORMATION created{};
	if(!CreateProcessW(candidate_dos.c_str(),cmd.data(),nullptr,nullptr,TRUE,
			CREATE_SUSPENDED|EXTENDED_STARTUPINFO_PRESENT|CREATE_NO_WINDOW|CREATE_UNICODE_ENVIRONMENT,
			env.data(),profile_dos.c_str(),&si.StartupInfo,&created))return false;
	next->process.h=created.hProcess;next->thread.h=created.hThread;next->pid=created.dwProcessId;
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_5");
	BOOL in_candidate=FALSE,in_helper=TRUE;
	FILETIME exit{},kernel{},user{};
	std::array<wchar_t,32768> queried{};
	DWORD cap=DWORD(queried.size());
	if(!next->pid||GetProcessId(next->process.h)!=next->pid||GetProcessIdOfThread(next->thread.h)!=next->pid||
			!IsProcessInJob(next->process.h,next->job.h,&in_candidate)||!in_candidate||
			!IsProcessInJob(next->process.h,owned.job.h,&in_helper)||in_helper||
			!GetProcessTimes(next->process.h,&next->birth,&exit,&kernel,&user)||
			(!next->birth.dwLowDateTime&&!next->birth.dwHighDateTime)||
			!QueryFullProcessImageNameW(next->process.h,0,queried.data(),&cap)||!cap||cap>=queried.size())return false;
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_6");
	auto mapped=std::wstring(queried.data(),cap);
	if(mapped.rfind(L"\\\\?\\",0)!=0)mapped=L"\\\\?\\"+mapped;
	Pin check;
	BY_HANDLE_FILE_INFORMATION mapped_id{};
	if(mapped!=candidate.image_path||pin(check,mapped,false)!=ERROR_SUCCESS||
			!identify(check,mapped,false,mapped_id)||!same_file(mapped_id,known)||
			!matches_hex(digest(check,want.size),want.sha)||WaitForSingleObject(next->process.h,0)!=WAIT_TIMEOUT)return false;
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_7");
	DWORD sent=0;
	if(!WriteFile(next->input.h,locator.data(),DWORD(locator.size()),&sent,nullptr)||sent!=locator.size())return false;
	CloseHandle(next->input.h);next->input.h=INVALID_HANDLE_VALUE;
	owned.review_main=std::move(next);
	print_line("TRENVOQ_REVIEW_TRACE prepare_review_main_job_suspended_8");
	return true; // deliberately SUSPENDED, no writer/activation/false readiness
}

bool SignedOwnerInventoryPins::run_review_candidate_main_with_offline_scope(SuspendedOwnedDispatcher &child) const {
#ifndef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
	(void)child;
	return false;
#else
	if(!child.held||child.held->review_issuer!=this||!child.held->review_main||
			!child.held->review_candidate||!child.held->lease||
			!child.held->lease->held||WaitForSingleObject(child.held->process.h,0)!=WAIT_TIMEOUT)return false;
	print_line("TRENVOQ_REVIEW_TRACE run_review_candidate_main_with_offline_scope_1");
	auto &owned=*child.held;
	auto &main=*owned.review_main;
	const auto &stage=*owned.review_candidate;
	if(main.resume_used.exchange(true)||main.thread.h==INVALID_HANDLE_VALUE)return false;
	Ref<Crypto> crypto=Crypto::create();
	if(crypto.is_null())return false;
	const auto rnd=crypto->generate_random_bytes(16);
	if(rnd.size()!=16)return false;
	std::array<uint8_t,16> key{};
	std::memcpy(key.data(),rnd.ptr(),key.size());
	print_line("TRENVOQ_REVIEW_TRACE run_review_candidate_main_with_offline_scope_2");
	auto offline=std::unique_ptr<trenvoq_fixture_offline::Scope>(new(std::nothrow)trenvoq_fixture_offline::Scope);
	if(!offline||!offline->protect_owned_fixture(stage.image_path,key)||!offline->active())return false;
	print_line("TRENVOQ_REVIEW_TRACE run_review_candidate_main_with_offline_scope_3");
	BY_HANDLE_FILE_INFORMATION exact{};
	if(!identify(stage.files[0],stage.image_path,false,exact)||!same_file(exact,stage.image_id)||
			!matches_hex(digest(stage.files[0],review_signed_rows.rows[0].size),review_signed_rows.rows[0].sha)||
			WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT||!offline->active())return false;
	main.offline=std::move(offline);
	print_line("TRENVOQ_REVIEW_TRACE run_review_candidate_main_with_offline_scope_4");
	if(ResumeThread(main.thread.h)!=1)return false;
	main.resumed=true;
	print_line("TRENVOQ_REVIEW_TRACE run_review_candidate_main_with_offline_scope_5");
	if(!send_owned_review_main_ticket(child,6500))return false;
	print_line("TRENVOQ_REVIEW_CANDIDATE_TICKET_SENT");
	return observe_review_main_receipt(child,10000)==trenvoq_fixture_main_ticket::ReadyVerdict::actual_main &&
			main.offline->active(); // observed actual Main only; no pointer write, no publication.
#endif
}

bool SignedOwnerInventoryPins::send_owned_review_main_ticket(SuspendedOwnedDispatcher &child,unsigned milliseconds) const {
	if(!child.held||child.held->review_issuer!=this||!child.held->review_main||
			!child.held->lease||milliseconds==0||milliseconds>12000)return false;
	auto &owned=*child.held;
	auto &main=*owned.review_main;
	if(!main.resumed||main.ticket_send_attempted.exchange(true)||main.detached_ticket.size()<2||main.detached_ticket.size()>1024||
			main.detached_signature.size()!=512||main.local_ready_server.h==INVALID_HANDLE_VALUE||
			signed_request.size()<546)return false;
	const auto size=diagnostic_word(signed_request.data()+8);
	if(size<2||size>8192||32u+size+512u!=signed_request.size())return false;
	const HANDLE pipe=main.local_ready_server.h;
	using ClientPid=BOOL(WINAPI *)(HANDLE,PULONG);
	const auto k=GetModuleHandleW(L"kernel32.dll");
	const auto get_peer=k?reinterpret_cast<ClientPid>(GetProcAddress(k,"GetNamedPipeClientProcessId")):nullptr;
	if(!get_peer)return false;
	const auto exact=[&](ULONG peer){
		BOOL candidate=FALSE,helper=TRUE;FILETIME born{},exit{},cpu{},usr{};
		return peer==main.pid&&GetProcessId(main.process.h)==peer&&
				WaitForSingleObject(main.process.h,0)==WAIT_TIMEOUT&&WaitForSingleObject(owned.process.h,0)==WAIT_TIMEOUT&&
				IsProcessInJob(main.process.h,main.job.h,&candidate)&&candidate&&
				IsProcessInJob(main.process.h,owned.job.h,&helper)&&!helper&&
				GetProcessTimes(main.process.h,&born,&exit,&cpu,&usr)&&CompareFileTime(&born,&main.birth)==0;
	};
	const auto start=GetTickCount64();
	ULONG peer=0;
	// Pinned local first instance; explicitly drive the server connection.
	// Use NOWAIT only for the connect deadline, never for the signed frames.
	DWORD mode=PIPE_READMODE_MESSAGE|PIPE_NOWAIT;
	if(!SetNamedPipeHandleState(pipe,&mode,nullptr,nullptr))return false;
	DWORD connect_status=ERROR_PIPE_LISTENING;
	for(;;) {
		if(!main.engine_stdout.pull(main.output.h)||!main.engine_stderr.pull(main.error.h)) {
			print_line("TRENVOQ_REVIEW_CANDIDATE_BOOT_STDIO_REFUSED");
			return false;
		}
		const BOOL attached=ConnectNamedPipe(pipe,nullptr);
		connect_status=attached?ERROR_SUCCESS:GetLastError();
		if((connect_status==ERROR_SUCCESS||connect_status==ERROR_PIPE_CONNECTED)&&get_peer(pipe,&peer))break;
		if((connect_status!=ERROR_PIPE_LISTENING&&connect_status!=ERROR_SUCCESS&&connect_status!=ERROR_PIPE_CONNECTED)||GetTickCount64()-start>=milliseconds||
				WaitForSingleObject(main.process.h,0)!=WAIT_TIMEOUT||
				WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT) {
			DWORD candidate_status=0xffffffffu;
			GetExitCodeProcess(main.process.h,&candidate_status);
			const DWORD engine_log_attr=GetFileAttributesW(main.engine_log.c_str());
			const bool seen_engine_log=engine_log_attr!=INVALID_FILE_ATTRIBUTES&&
					!(engine_log_attr&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY));
			print_line(vformat("TRENVOQ_REVIEW_CANDIDATE_ENGINE_LOG_CREATED %d",int(seen_engine_log)));
			print_line(vformat("TRENVOQ_REVIEW_CANDIDATE_BOOT_DIAGNOSTIC marks=%d stdout=%d stderr=%d",
					int(main.engine_stderr.marks),int64_t(main.engine_stdout.total),int64_t(main.engine_stderr.total)));
			print_line(vformat("TRENVOQ_REVIEW_CANDIDATE_CONNECT_DENIED status=%d process=%d",int64_t(connect_status),int64_t(candidate_status)));
			return false;
		}
		Sleep(10);
	}
	mode=PIPE_READMODE_MESSAGE|PIPE_WAIT;
	if(!SetNamedPipeHandleState(pipe,&mode,nullptr,nullptr)||!get_peer(pipe,&peer)||!exact(peer))return false;
	print_line("TRENVOQ_REVIEW_CANDIDATE_TICKET_PEER_BOUND");
	std::array<uint8_t,12> metadata{};
	std::memcpy(metadata.data(),"TQBT",4);
	diagnostic_word(metadata.data()+4,main.detached_ticket.size());diagnostic_word(metadata.data()+8,size);
	const auto write=[&](const uint8_t *bytes,DWORD amount) {
		DWORD n=0;
		return amount>0&&amount<=8192&&GetTickCount64()-start<milliseconds&&
				get_peer(pipe,&peer)&&exact(peer)&&WriteFile(pipe,bytes,amount,&n,nullptr)&&n==amount;
	};
	// Requires the exact parent worker deadline/cancellation when resumed.
	// No shell/pipe/path input may choose the receiver or the ticket bytes.
	const bool sent=write(metadata.data(),DWORD(metadata.size()))&&write(main.detached_ticket.ptr(),main.detached_ticket.size())&&
			write(main.detached_signature.ptr(),512)&&write(signed_request.data()+32,size)&&
			write(signed_request.data()+32+size,512);
	main.ticket_sent.store(sent);
	return sent;
}

trenvoq_fixture_main_ticket::ReadyVerdict SignedOwnerInventoryPins::observe_review_main_receipt(
		SuspendedOwnedDispatcher &child,unsigned milliseconds) const {
	using namespace trenvoq_fixture_main_ticket;
	if(!child.held||child.held->review_issuer!=this||!child.held->review_main||!child.held->review_candidate||
			!child.held->lease||milliseconds<1||milliseconds>12000)return ReadyVerdict::denied;
	auto &owned=*child.held;
	auto &next=*owned.review_main;
	const HANDLE server=next.local_ready_server.h;
	if(!next.resumed||!next.ticket_sent.load()||!server||server==INVALID_HANDLE_VALUE||next.observation_used.exchange(true))
		return ReadyVerdict::denied;
	DWORD flags=0;
	if(!GetNamedPipeInfo(server,&flags,nullptr,nullptr,nullptr)||(flags&5u)!=5u)return ReadyVerdict::denied;
	using ClientPid=BOOL(WINAPI *)(HANDLE,PULONG);
	const auto k=GetModuleHandleW(L"kernel32.dll");
	const auto identify_client=k?reinterpret_cast<ClientPid>(GetProcAddress(k,"GetNamedPipeClientProcessId")):nullptr;
	const auto live=[&](){
		ULONG pid=0;
		BOOL candidate=FALSE,helper=TRUE;
		FILETIME born{},exit{},cpu{},user{};
		return identify_client&&identify_client(server,&pid)&&pid==next.pid&&
				GetProcessId(next.process.h)==pid&&
				WaitForSingleObject(next.process.h,0)==WAIT_TIMEOUT&&WaitForSingleObject(owned.process.h,0)==WAIT_TIMEOUT&&
				IsProcessInJob(next.process.h,next.job.h,&candidate)&&candidate&&
				IsProcessInJob(next.process.h,owned.job.h,&helper)&&!helper&&
				GetProcessTimes(next.process.h,&born,&exit,&cpu,&user)&&CompareFileTime(&born,&next.birth)==0;
	};
	const ULONGLONG start=GetTickCount64();
	if(!live())return ReadyVerdict::denied;
	do {
		if(!next.engine_stdout.pull(next.output.h)||!next.engine_stderr.pull(next.error.h))return ReadyVerdict::denied;
		DWORD available=0, left=0;
		if(!PeekNamedPipe(server,nullptr,0,nullptr,&available,&left))return ReadyVerdict::missing;
		if(available) {
			ReadyWire wire{};
			if(left!=wire.size()||available!=wire.size())return ReadyVerdict::invalid;
			DWORD got=0;
			if(!ReadFile(server,wire.data(),DWORD(wire.size()),&got,nullptr)||got!=wire.size()||!live())
				return ReadyVerdict::invalid;
			const auto birth=(std::uint64_t(next.birth.dwHighDateTime)<<32)|next.birth.dwLowDateTime;
			return check_owned_main_packet(wire,next.ticket,next.pid,birth);
		}
		if(!live())return ReadyVerdict::missing;
		Sleep(10);
	}while(GetTickCount64()-start<milliseconds);
	return ReadyVerdict::timed_out;
}

#ifdef TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED
namespace {
struct FixtureMainClient {
	Pin pipe, owner, owner_image, self_image, scratch;
	DWORD owner_pid=0;
	FILETIME owner_birth{};
	trenvoq_fixture_main_ticket::ApprovedTicket ticket;
	bool reported=false;
};
std::unique_ptr<FixtureMainClient> main_client;
std::atomic_bool main_client_used{false};
bool get_mapped_review_image(HANDLE process,std::wstring &path) {
	std::array<wchar_t,32768> buf{};DWORD cap=DWORD(buf.size());
	if(!QueryFullProcessImageNameW(process,0,buf.data(),&cap)||!cap||cap>=buf.size())return false;
	path.assign(buf.data(),cap);
	if(path.rfind(L"\\\\?\\",0)!=0)path=L"\\\\?\\"+path;
	return path.size()>=14 && path.substr(path.size()-14)==L"\\AuroraFox.exe";
}
bool review_client_expected_peer(FixtureMainClient &c) {
	using Pid=BOOL(WINAPI *)(HANDLE,PULONG);
	const auto k=GetModuleHandleW(L"kernel32.dll");
	const auto who=k?reinterpret_cast<Pid>(GetProcAddress(k,"GetNamedPipeServerProcessId")):nullptr;
	ULONG id=0;FILETIME born{},exit{},cpu{},usr{};
	return who&&who(c.pipe.h,&id)&&c.owner_pid!=0&&id==c.owner_pid&&GetProcessId(c.owner.h)==id&&
			WaitForSingleObject(c.owner.h,0)==WAIT_TIMEOUT&&GetProcessTimes(c.owner.h,&born,&exit,&cpu,&usr)&&
			CompareFileTime(&born,&c.owner_birth)==0;
}
bool review_read_pipe_bounded(HANDLE pipe,uint8_t *p,DWORD n,ULONGLONG until,bool message) {
	if(!p||!n||n>8u*1024u*1024u+512u)return false;
	do {
		DWORD bytes=0,left=0;
		if(!PeekNamedPipe(pipe,nullptr,0,nullptr,&bytes,&left))return false;
		if(message&&bytes&&left!=n)return false;
		if(!message&&bytes>n)return false;
		if(bytes>=n) {
			DWORD got=0;
			return ReadFile(pipe,p,n,&got,nullptr)&&got==n;
		}
		Sleep(5);
	}while(GetTickCount64()<until);
	return false;
}
bool verify_review_main_target(const PackedByteArray &raw,const PackedByteArray &sig,
		const std::string &candidate_sha,uint64_t candidate_size,std::string &target_hash) {
	if(!trenvoq_release_trust::verify_detached_signature(raw,sig))return false;
	using namespace owner_inventory;
	owner_inventory::Node result;
	if(!StrictJson(std::string_view(reinterpret_cast<const char*>(raw.ptr()),raw.size())).parse(result)||
			!result.at("channel").text("stable")||!result.at("version").text("1.5.0.9")||
			result.at("schema_version").kind!='n'||result.at("schema_version").atom!="2")return false;
	const auto &scope=result.at("windows_managed");
	const auto &manifest=scope.at("managed_files");
	if(!scope.keys(7)||!scope.at("schema").text("trenvoq.windows.managed.v2")||
			!scope.at("layout").text("trenvoq.windows.managed-core.v1")||
			!scope.at("target_version").text("1.5.0.9")||
			!scope.at("min_compatible_version").text("1.5.0.5")||
			manifest.kind!='['||manifest.items.size()!=3)return false;
	std::array<owner_inventory::Row,3> rows_seen{};
	for(const auto &item:manifest.items) {
		bool found=false;
		for(std::size_t i=0;i<paths.size();++i)if(item.at("path").text(paths[i])) {
			if(rows_seen[i].second||!row(item,paths[i],(i?8:256)*mib,rows_seen[i]))return false;
			found=true;break;
		}
		if(!found)return false;
	}
	if(rows_seen[0].first!=candidate_sha||rows_seen[0].second!=candidate_size)return false;
	const auto hash=bytes_sha256(raw.ptr(),raw.size()).ascii();
	if(hash.length()!=64)return false;
	target_hash.assign(hash.get_data(),hash.length());
	return true;
}
}

bool fixture_candidate_verify_main_ticket_once() {
	const auto mark=[](char stage) {
		const HANDLE output=GetStdHandle(STD_ERROR_HANDLE);
		char marker[]="TRENVOQ_MAIN_CHILD_TRACE_0\n";
		marker[sizeof(marker)-3]=stage;
		DWORD written=0;
		if(output&&output!=INVALID_HANDLE_VALUE&&GetFileType(output)==FILE_TYPE_PIPE)
			WriteFile(output,marker,sizeof(marker)-1,&written,nullptr);
	};
	mark('1');
	if(main_client_used.exchange(true))return false;
	const ULONGLONG until=GetTickCount64()+7500;
	const HANDLE bootstrap=GetStdHandle(STD_INPUT_HANDLE);
	static constexpr std::string_view prefix="TQMN";
	std::array<uint8_t,36> locator{};
	if(!bootstrap||bootstrap==INVALID_HANDLE_VALUE||GetFileType(bootstrap)!=FILE_TYPE_PIPE||
			!review_read_pipe_bounded(bootstrap,locator.data(),DWORD(locator.size()),until,false)||
			std::memcmp(locator.data(),prefix.data(),prefix.size())!=0)return false;
	mark('2');
	std::wstring name=L"\\\\.\\pipe\\trenvoq-owned-candidate-review-";
	for(std::size_t i=4;i<locator.size();++i){
		const auto b=locator[i];if(!((b>='0'&&b<='9')||(b>='a'&&b<='f')))return false;
		name+=wchar_t(b);
	}
	auto peer=std::unique_ptr<FixtureMainClient>(new(std::nothrow)FixtureMainClient);
	if(!peer)return false;
	peer->pipe.h=CreateFileW(name.c_str(),GENERIC_READ|GENERIC_WRITE|FILE_READ_ATTRIBUTES,0,nullptr,
			OPEN_EXISTING,SECURITY_SQOS_PRESENT|SECURITY_IDENTIFICATION,nullptr);
	if(peer->pipe.h==INVALID_HANDLE_VALUE)return false;
	mark('3');
	DWORD mode=PIPE_READMODE_MESSAGE;
	if(!SetNamedPipeHandleState(peer->pipe.h,&mode,nullptr,nullptr))return false;
	using Pid=BOOL(WINAPI *)(HANDLE,PULONG);
	const auto k=GetModuleHandleW(L"kernel32.dll");
	const auto who=k?reinterpret_cast<Pid>(GetProcAddress(k,"GetNamedPipeServerProcessId")):nullptr;
	ULONG p=0;FILETIME leave{},cpu{},usr{};
	if(!who||!who(peer->pipe.h,&p)||!p||p==GetCurrentProcessId())return false;
	peer->owner_pid=p;
	peer->owner.h=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION|SYNCHRONIZE,FALSE,p);
	if(!peer->owner.h){peer->owner.h=INVALID_HANDLE_VALUE;return false;}
	if(!GetProcessTimes(peer->owner.h,&peer->owner_birth,&leave,&cpu,&usr)||!review_client_expected_peer(*peer))return false;
	mark('4');
	std::wstring parent_path,self_path;
	BY_HANDLE_FILE_INFORMATION parent_id{},self_id{};
	if(!get_mapped_review_image(peer->owner.h,parent_path)||
			!get_mapped_review_image(GetCurrentProcess(),self_path)||
			pin(peer->owner_image,parent_path,false)!=ERROR_SUCCESS||pin(peer->self_image,self_path,false)!=ERROR_SUCCESS||
			!identify(peer->owner_image,parent_path,false,parent_id)||!identify(peer->self_image,self_path,false,self_id)||
			same_file(parent_id,self_id)||!length(parent_id)||!length(self_id)||length(parent_id)>256u*1024u*1024u||
			length(self_id)>256u*1024u*1024u)return false;
	const auto old_hash=digest(peer->owner_image,length(parent_id)).ascii();
	const auto self_hash=digest(peer->self_image,length(self_id)).ascii();
	if(old_hash.length()!=64||self_hash.length()!=64)return false;
	mark('5');
	std::array<uint8_t,12> metadata{};
	if(!review_read_pipe_bounded(peer->pipe.h,metadata.data(),DWORD(metadata.size()),until,true)||
			std::memcmp(metadata.data(),"TQBT",4)!=0)return false;
	const auto ticket_size=diagnostic_word(metadata.data()+4),target_size=diagnostic_word(metadata.data()+8);
	if(ticket_size<2||ticket_size>1024||target_size<2||target_size>8u*1024u*1024u)return false;
	PackedByteArray ticket,ticket_sig,target,target_sig;
	for(auto field : {std::pair{&ticket,ticket_size},std::pair{&ticket_sig,512u},std::pair{&target,target_size},std::pair{&target_sig,512u}}) {
		if(field.first->resize(field.second)!=OK||
				!review_read_pipe_bounded(peer->pipe.h,field.first->ptrw(),field.second,until,true))return false;
	}
	mark('6');
	std::string target_hash;
	if(!verify_review_main_target(target,target_sig,std::string(self_hash.get_data(),self_hash.length()),
				length(self_id),target_hash)||!trenvoq_release_trust::verify_detached_signature(ticket,ticket_sig)||
			!trenvoq_fixture_main_ticket::parse_after_independent_fixture_signature(
				std::string_view(reinterpret_cast<const char*>(ticket.ptr()),ticket.size()),
				std::string_view(old_hash.get_data(),old_hash.length()),std::string_view(self_hash.get_data(),self_hash.length()),
				target_hash,peer->ticket))return false;
	const auto pos=self_path.rfind(L"\\.tq-generations\\generation-");
	if(pos==std::wstring::npos)return false;
	std::wstring scratch=self_path.substr(0,pos)+L"\\tq-review-main-";
	for(char n:peer->ticket.nonce.substr(0,32))scratch+=wchar_t(n);
	std::array<wchar_t,32768> profile{};
	const DWORD n=GetEnvironmentVariableW(L"APPDATA",profile.data(),DWORD(profile.size()));
	if(!n||n>=profile.size())return false;
	std::wstring raw_profile(profile.data(),n);
	if(raw_profile.rfind(L"\\\\?\\",0)!=0)raw_profile=L"\\\\?\\"+raw_profile;
	if(raw_profile!=scratch||
			!hold_directory(peer->scratch,scratch,self_id.dwVolumeSerialNumber)||
			!private_owner_acl(peer->scratch,OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE)||
			!review_client_expected_peer(*peer))return false;
	mark('7');
	main_client=std::move(peer);
	return true;
}
bool fixture_candidate_main_grant_live() {
	return main_client&&!main_client->reported&&review_client_expected_peer(*main_client);
}
bool fixture_candidate_report_main_ready() {
	if(!fixture_candidate_main_grant_live())return false;
	auto *tree=SceneTree::get_singleton();
	auto *scene=tree?tree->get_current_scene():nullptr;
	if(!scene||scene->get_scene_file_path()!="res://main.tscn"||!scene->is_ready())return false;
	auto &peer=*main_client;
	peer.reported=true;
	FILETIME born{},exit{},cpu{},usr{};
	if(!GetProcessTimes(GetCurrentProcess(),&born,&exit,&cpu,&usr))return false;
	trenvoq_fixture_main_ticket::ReadyWire wire{};
	std::memcpy(wire.data(),"TQMR",4);diagnostic_word(wire.data()+4,GetCurrentProcessId());
	diagnostic_word(wire.data()+8,born.dwLowDateTime);diagnostic_word(wire.data()+12,born.dwHighDateTime);
	const auto hex=[](char c){return c<='9'?c-'0':10+c-'a';};
	const std::array<std::string_view,3> keys={peer.ticket.nonce,peer.ticket.candidate_sha,peer.ticket.target_sha};
	for(std::size_t i=0;i<3;++i)for(std::size_t j=0;j<32;++j)
		wire[16+i*32+j]=uint8_t(hex(keys[i][2*j])*16+hex(keys[i][2*j+1]));
	wire[112]=1;
	DWORD wrote=0;
	return review_client_expected_peer(peer)&&WriteFile(peer.pipe.h,wire.data(),DWORD(wire.size()),&wrote,nullptr)&&wrote==wire.size();
}
void fixture_candidate_cancel_main(){ main_client.reset(); }
#endif

bool SignedOwnerInventoryPins::duplicate_review_original_owner_once(SuspendedOwnedDispatcher &child,
		trenvoq_owned_lease::Wire &wire) const {
	wire={};
	if (!pins || !pins->held || !child.held || child.held->review_issuer!=this ||
			!child.held->lease || !child.held->lease->held || child.held->review_original_sent.exchange(true)) return false;
	const auto &source=*pins->held;
	auto &owned=*child.held;
	const auto &scope=*owned.lease->held;
	const DWORD own_pid=GetCurrentProcessId();
	if (source.pid!=own_pid || !source.install_slot || source.install_slot>=source.directories.size()) return false;
	BOOL in_job=FALSE;
	FILETIME born{}, child_born{}, exit{}, kernel{}, user{};
	if (!IsProcessInJob(owned.process.h,owned.job.h,&in_job)||!in_job||
			WaitForSingleObject(owned.process.h,0)!=WAIT_TIMEOUT||
			!GetProcessTimes(owned.process.h,&child_born,&exit,&kernel,&user)||
			CompareFileTime(&child_born,&owned.creation)!=0||
			!GetProcessTimes(GetCurrentProcess(),&born,&exit,&kernel,&user)) return false;
	const auto bytes=signed_request.size();
	if(bytes<546||bytes>32+8u*1024u*1024u+512u)return false;
	const auto count=diagnostic_word(signed_request.data()+8);
	if(count<2||32u+count+512u!=bytes)return false;
	const auto target=bytes_sha256(signed_request.data()+32,count).ascii();
	if(target.length()!=64)return false;

	trenvoq_owned_lease::Claim claim;
	claim.pid=own_pid;
	claim.born=(std::uint64_t(born.dwHighDateTime)<<32)|born.dwLowDateTime;
	const auto hex=[](char c)->int {return c>='0'&&c<='9'?c-'0':c>='a'&&c<='f'?10+c-'a':-1;};
	for(std::size_t i=0;i<32;++i) {
		const int high=hex(target[i*2]),low=hex(target[i*2+1]);
		if(high<0||low<0)return false;
		claim.target[i]=uint8_t(high*16+low);
	}
	const std::array<HANDLE,4> fixed={source.directories[source.install_slot].h,source.image.h,source.peer.h,scope.lease.h};
	const auto abort=[&]() {
		TerminateJobObject(owned.job.h,1);
		WaitForSingleObject(owned.process.h,2000);
		wire={};
		return false;
	};
	for(std::size_t i=0;i<fixed.size();++i) {
		HANDLE there=nullptr;
		if(!fixed[i]||fixed[i]==INVALID_HANDLE_VALUE||
				!DuplicateHandle(GetCurrentProcess(),fixed[i],owned.process.h,&there,0,FALSE,DUPLICATE_SAME_ACCESS))
			return abort();
		claim.inherited[i]=reinterpret_cast<ULONG_PTR>(there);
	}
	if(!trenvoq_owned_lease::valid(claim))return abort();
	wire=trenvoq_owned_lease::encode(claim);
	// The first owner's original is still held by 'owned', fenced by its Job,
	// until the entire authenticated lifecycle EOF/cleanup. Do not send this
	// frame over TQP2 or resume/activate a candidate here.
	return true;
}
#endif

struct SuspendedOwnedDispatcher::Impl::Exchange {
	std::unique_ptr<SuspendedOwnedDispatcher> child;
	std::vector<uint8_t> request;
	DiagnosticHash nonce{}, binding{};
	std::atomic_bool canceled{false};
	std::atomic_bool parsed_only{false};
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	bool review=false, canonical=false, main_review=false, pointer_review=false, dead_first_review=false;
	PackedByteArray bridge, bridge_sig, changed_app;
	std::string changed_sha;
	Pin canonical_offer_available, canonical_reply, fixture_pointer_committed, fixture_pointer_restore;
	trenvoq_owned_candidate::Offer canonical_offer{};
	std::array<uint8_t,88> fixture_pointer_wire{};
	std::atomic_bool canonical_approved{false};
	std::atomic_bool fixture_pointer_restored{false};
	std::atomic_bool fixture_pointer_never_switched{false};
	trenvoq_owned_lease::Wire original{};
	std::atomic_bool review_closed{false};
#endif
};

unsigned __stdcall SuspendedOwnedDispatcher::Impl::worker(void *opaque) {
	const auto transfer=std::unique_ptr<std::shared_ptr<Exchange>>(static_cast<std::shared_ptr<Exchange> *>(opaque));
	const auto &e=**transfer;
	auto &proc=*e.child->held;
	// Cancellation uses the same process Job plus CancelSynchronousIo from the
	// owning thread. Neither IO pump nor child receives authority handles.
	const auto move_bytes=[&e](HANDLE pipe,uint8_t *bytes,size_t size,bool writing) {
		while (size) {
			if (e.canceled.load()) return false;
			const DWORD take=DWORD(std::min<size_t>(size,65536));
			DWORD actual=0;
			const bool ok=writing?WriteFile(pipe,bytes,take,&actual,nullptr):ReadFile(pipe,bytes,take,&actual,nullptr);
			if (!ok || actual==0 || actual>take) return false;
			bytes+=actual;size-=actual;
		}
		return true;
	};
	const auto eof=[&e](HANDLE pipe) {
		if (e.canceled.load()) return false;
		uint8_t byte=0; DWORD read=0;
		return !ReadFile(pipe,&byte,1,&read,nullptr) && GetLastError()==ERROR_BROKEN_PIPE && read==0;
	};
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	if(e.review) {
		uint8_t select[4]={'T','Q','L',uint8_t(e.canonical?'G':'0')};
		if(!move_bytes(proc.input.h,select,sizeof(select),true))return 20;
		CloseHandle(proc.input.h);proc.input.h=INVALID_HANDLE_VALUE;
		std::array<uint8_t,36> server{};
		if(!move_bytes(proc.output.h,server.data(),server.size(),false)||std::memcmp(server.data(),"TQLS",4)!=0)return 21;
		std::wstring name=L"\\\\.\\pipe\\trenvoq-owned-lease-review-";
		for(std::size_t i=4;i<server.size();++i) {
			const auto b=server[i];
			if(!((b>='0'&&b<='9')||(b>='a'&&b<='f')))return 22;
			name+=wchar_t(b);
		}
		Pin pipe;
		// Inbound private helper server; one connect attempt. No impersonation,
		// no fallback endpoint and no request until exact kernel server PID.
		pipe.h=CreateFileW(name.c_str(),GENERIC_WRITE|FILE_READ_ATTRIBUTES,0,nullptr,
				OPEN_EXISTING,SECURITY_SQOS_PRESENT|SECURITY_IDENTIFICATION,nullptr);
		if(pipe.h==INVALID_HANDLE_VALUE)return 23;
		ULONG server_pid=0;
		FILETIME birth{}, exit{}, kernel{}, user{};
		using KernelServerPid=BOOL (WINAPI *)(HANDLE,PULONG);
		const auto kernel32=GetModuleHandleW(L"kernel32.dll");
		const auto get_server=kernel32?reinterpret_cast<KernelServerPid>(GetProcAddress(kernel32,"GetNamedPipeServerProcessId")):nullptr;
		if(!get_server||!get_server(pipe.h,&server_pid)||!server_pid||
				server_pid!=GetProcessId(proc.process.h)||
				WaitForSingleObject(proc.process.h,0)!=WAIT_TIMEOUT||
				!GetProcessTimes(proc.process.h,&birth,&exit,&kernel,&user)||
				CompareFileTime(&birth,&proc.creation)!=0)return 24;
		const auto one=[&](const uint8_t *p,std::size_t n) {
			DWORD wrote=0;
			return !e.canceled.load()&&p&&n>0&&n<=8u*1024u*1024u&&
					WriteFile(pipe.h,p,DWORD(n),&wrote,nullptr)&&wrote==n;
		};
		const uint32_t target_size=diagnostic_word(e.request.data()+8);
		std::array<uint8_t,28> header{};
		std::memcpy(header.data(),"TQLP",4);
		diagnostic_word(header.data()+4,e.bridge.size());
		diagnostic_word(header.data()+8,target_size);
		std::memcpy(header.data()+12,e.request.data()+16,16);
		if(!one(header.data(),header.size())||!one(e.bridge.ptr(),e.bridge.size())||
				!one(e.bridge_sig.ptr(),e.bridge_sig.size())||!one(e.request.data()+32,target_size)||
				!one(e.request.data()+32+target_size,512)||!one(e.original.data(),e.original.size()))return 25;
		std::array<uint8_t,4> answer{};
		if(e.canonical) {
			std::array<uint8_t,37> demand_start{};
			std::memcpy(demand_start.data(),"TQCN",4);
			std::memcpy(demand_start.data()+4,e.nonce.data(),e.nonce.size());
			demand_start[36]=e.pointer_review?1:0;
			if(!one(demand_start.data(),demand_start.size()))return 26;
			std::uint32_t prev_index=0;
			std::uint64_t prev_offset=0;
			bool seen=false, offered=false;
			for(std::size_t i=0;i<65536;++i) {
				if(!move_bytes(proc.output.h,answer.data(),answer.size(),false))return 27;
				if(std::memcmp(answer.data(),"TQSO",4)==0) {
					auto &offer=(*transfer)->canonical_offer;
					std::memcpy(offer.data(),answer.data(),answer.size());
					if(!move_bytes(proc.output.h,offer.data()+4,offer.size()-4,false))return 28;
					if(!SetEvent(e.canonical_offer_available.h))return 38;
					if(WaitForSingleObject(e.canonical_reply.h,e.main_review?26000:15000)!=WAIT_OBJECT_0)return 39;
					if(!e.canonical_approved.load())return 40;
					offered=true;break;
				}
				trenvoq_review_parts::Frame frame{};
				std::memcpy(frame.data(),answer.data(),answer.size());
				trenvoq_review_parts::Demand want{};
				if(!move_bytes(proc.output.h,frame.data()+4,frame.size()-4,false)||
						!trenvoq_review_parts::parse(frame,want))return 29;
				constexpr std::uint64_t chunk=16u*1024u*1024u;
				const auto base=std::uint64_t(want.index)*chunk;
				const auto total=std::uint64_t(e.changed_app.size());
				if(base>=total)return 30;
				const auto size=std::min(chunk,total-base);
				if(!trenvoq_review_parts::approved_range(want,e.changed_sha,want.index,want.offset,size)||
						(seen&&(want.index<prev_index||
						(want.index==prev_index&&want.offset!=prev_offset))))return 31;
				// Full fixture changed app was independently hashed by native
				// owner against its immutable signed target before any launch.
				if(!one(e.changed_app.ptr()+base+want.offset,want.count))return 32;
				prev_index=want.index;prev_offset=want.offset+want.count;seen=true;
			}
			if(!offered)return 33;
			if(e.dead_first_review) {
				if(!one(e.fixture_pointer_wire.data(),e.fixture_pointer_wire.size())||
						!move_bytes(proc.output.h,answer.data(),answer.size(),false)||std::memcmp(answer.data(),"TQNX",4)!=0)return 41;
				(*transfer)->fixture_pointer_never_switched.store(true);
			} else if(e.pointer_review) {
				if(!one(e.fixture_pointer_wire.data(),e.fixture_pointer_wire.size())||
						!move_bytes(proc.output.h,answer.data(),answer.size(),false)||std::memcmp(answer.data(),"TQMP",4)!=0||
						!SetEvent(e.fixture_pointer_committed.h)||WaitForSingleObject(e.fixture_pointer_restore.h,5000)!=WAIT_OBJECT_0)return 34;
				auto restore=e.fixture_pointer_wire;
				std::memcpy(restore.data(),"TQMB",4);
				if(!one(restore.data(),restore.size())||
						!move_bytes(proc.output.h,answer.data(),answer.size(),false)||std::memcmp(answer.data(),"TQMD",4)!=0)return 35;
				(*transfer)->fixture_pointer_restored.store(true);
			}
		} else if(!move_bytes(proc.output.h,answer.data(),answer.size(),false)||
				std::memcmp(answer.data(),"TQLA",4)!=0)return 36;
		if(!one(reinterpret_cast<const uint8_t *>("TQLC"),4)||
				!move_bytes(proc.output.h,answer.data(),answer.size(),false)||std::memcmp(answer.data(),"TQLE",4)!=0||
				!eof(proc.output.h)||!eof(proc.error.h))return 37;
		(*transfer)->review_closed.store(true);
		return 0;
	}
#endif
	auto intro=diagnostic_bootstrap(uint32_t(e.request.size()),e.nonce);
	DiagnosticReply response{};
	if (!move_bytes(proc.input.h,intro.data(),intro.size(),true) ||
			!move_bytes(proc.input.h,const_cast<uint8_t *>(e.request.data()),e.request.size(),true) ||
			!move_bytes(proc.output.h,response.data(),response.size(),false) ||
			!diagnostic_parsed_only(response,0,0,e.nonce,e.binding)) return 1;
	auto probe=diagnostic_control(1,1,e.nonce,e.binding);
	if (!move_bytes(proc.input.h,probe.data(),probe.size(),true) ||
			!move_bytes(proc.output.h,response.data(),response.size(),false) ||
			!diagnostic_parsed_only(response,1,1,e.nonce,e.binding)) return 1;
	auto close=diagnostic_control(2,2,e.nonce,e.binding);
	if (!move_bytes(proc.input.h,close.data(),close.size(),true)) return 1;
	CloseHandle(proc.input.h);proc.input.h=INVALID_HANDLE_VALUE;
	if (!move_bytes(proc.output.h,response.data(),response.size(),false) ||
			!diagnostic_parsed_only(response,2,2,e.nonce,e.binding) ||
			!eof(proc.output.h) || !eof(proc.error.h)) return 1;
	(*transfer)->parsed_only.store(true);
	return 0;
}

#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
DispatcherProbeReply SignedOwnerInventoryPins::run_exact_owned_dispatcher_diagnostic_once() { return run_review_or_diagnostic(false); }
bool SignedOwnerInventoryPins::run_owned_lease_stage_for_disposable_review_once() {
	return run_review_or_diagnostic(true)==DispatcherProbeReply::review_stage_closed;
}
bool SignedOwnerInventoryPins::run_owned_canonical_cache_for_disposable_review_once(const PackedByteArray &changed_app) {
	return run_review_or_diagnostic(true,&changed_app)==DispatcherProbeReply::review_canonical_repinned;
}
bool SignedOwnerInventoryPins::run_owned_main_preparation_for_disposable_review_once(const PackedByteArray &changed_app,
		const PackedByteArray &ticket,const PackedByteArray &ticket_sig) {
	const auto result=run_review_or_diagnostic(true,&changed_app,&ticket,&ticket_sig);
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
	wchar_t mode[32]{};
	const auto len=GetEnvironmentVariableW(L"TRENVOQ_OWNED_RESUME_MODE",mode,32);
	const bool dead_first=len==13&&std::wstring_view(mode,len)==L"released_dead";
	return result==(dead_first?DispatcherProbeReply::review_private_dead_first_denied:DispatcherProbeReply::review_private_committed_rolled_back);
#else
	return result==DispatcherProbeReply::review_main_prepared_suspended;
#endif
}
DispatcherProbeReply SignedOwnerInventoryPins::run_review_or_diagnostic(bool review,const PackedByteArray *canonical_bytes,
		const PackedByteArray *ticket,const PackedByteArray *ticket_sig) {
#else
DispatcherProbeReply SignedOwnerInventoryPins::run_exact_owned_dispatcher_diagnostic_once() {
#endif
	// No wire is supplied via the caller. This is the exact signed envelope
	// retained at verify() before taking filesystem/process authority.
	if (retained_cache_role || signed_request.size()<546 || signed_request.size()>32+8u*1024u*1024u+512u) return DispatcherProbeReply::denied;
	auto probe=std::shared_ptr<SuspendedOwnedDispatcher::Impl::Exchange>(new(std::nothrow) SuspendedOwnedDispatcher::Impl::Exchange);
	if (!probe) return DispatcherProbeReply::denied;
	probe->request=signed_request;
	Ref<Crypto> crypto=Crypto::create();
	if (crypto.is_null()) return DispatcherProbeReply::denied;
	const auto nonce=crypto->generate_random_bytes(32);
	Ref<HashingContext> hash;
	hash.instantiate();
	PackedByteArray exact;
	if (nonce.size()!=32 || exact.resize(probe->request.size())!=OK ||
			hash->start(HashingContext::HASH_SHA256)!=OK) return DispatcherProbeReply::denied;
	std::memcpy(exact.ptrw(),probe->request.data(),probe->request.size());
	if (hash->update(exact)!=OK) return DispatcherProbeReply::denied;
	const auto binding=hash->finish();
	if (binding.size()!=32) return DispatcherProbeReply::denied;
	std::memcpy(probe->nonce.data(),nonce.ptr(),32);std::memcpy(probe->binding.data(),binding.ptr(),32);
	if (!std::any_of(probe->nonce.begin(),probe->nonce.end(),[](uint8_t b){return b!=0;}) ||
			!std::any_of(probe->binding.begin(),probe->binding.end(),[](uint8_t b){return b!=0;})) return DispatcherProbeReply::denied;
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	if(canonical_bytes) {
		const auto &want=review_signed_rows.rows[0];
		if(!review||!want.size||canonical_bytes->size()!=int64_t(want.size)||
				!matches_hex(bytes_sha256(canonical_bytes->ptr(),canonical_bytes->size()),want.sha))
			return DispatcherProbeReply::denied;
		probe->changed_app=*canonical_bytes;probe->changed_sha=want.sha;probe->canonical=true;
		if(ticket||ticket_sig) {
			if(!ticket||!ticket_sig||!pins||!pins->held||pins->held->pid!=GetCurrentProcessId()||
					ticket->size()<2||ticket->size()>1024||ticket_sig->size()!=512||
					!trenvoq_release_trust::verify_detached_signature(*ticket,*ticket_sig))return DispatcherProbeReply::denied;
			const auto old=digest(pins->held->image,length(pins->held->image_id)).ascii();
			trenvoq_fixture_main_ticket::ApprovedTicket expected;
			if(!trenvoq_fixture_main_ticket::parse_after_independent_fixture_signature(
					std::string_view(reinterpret_cast<const char*>(ticket->ptr()),ticket->size()),
					std::string_view(old.get_data(),old.length()),want.sha,review_signed_rows.manifest,expected))
				return DispatcherProbeReply::denied;
			const auto hex=[](char c){return c<='9'?c-'0':10+c-'a';};
			for(std::size_t i=0;i<32;++i)probe->nonce[i]=uint8_t(hex(expected.nonce[i*2])*16+hex(expected.nonce[i*2+1]));
			probe->main_review=true;
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
			probe->pointer_review=true;
			wchar_t mode[32]{};
			const auto len=GetEnvironmentVariableW(L"TRENVOQ_OWNED_RESUME_MODE",mode,32);
			const bool dead_first=len==13&&std::wstring_view(mode,len)==L"released_dead";
			probe->dead_first_review=dead_first;
			const auto alloc=[](Pin &event) {
				event.h=CreateEventW(nullptr,TRUE,FALSE,nullptr);
				if(event.h)return true;
				event.h=INVALID_HANDLE_VALUE;
				return false;
			};
			if(!alloc(probe->fixture_pointer_committed)||!alloc(probe->fixture_pointer_restore))
				return DispatcherProbeReply::denied;
#endif
			// Cache owner uses the authenticated detached nonce. Prior
			// diagnostic TQP2 and canonical-only review keep fresh native RNG.
		}
		probe->canonical_offer_available.h=CreateEventW(nullptr,TRUE,FALSE,nullptr);
		probe->canonical_reply.h=CreateEventW(nullptr,TRUE,FALSE,nullptr);
		if(!probe->canonical_offer_available.h||!probe->canonical_reply.h) {
			if(!probe->canonical_offer_available.h)probe->canonical_offer_available.h=INVALID_HANDLE_VALUE;
			if(!probe->canonical_reply.h)probe->canonical_reply.h=INVALID_HANDLE_VALUE;
			return DispatcherProbeReply::denied;
		}
	}
#endif
	probe->child=create_suspended_existing_dispatcher_once();
	if (!probe->child) return DispatcherProbeReply::denied;
#if defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
	if(probe->main_review) print_line("TRENVOQ_REVIEW_HELPER_SUSPENDED");
#endif
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	if(review) {
		if(review_signed_bridge.size()<2||review_signed_bridge.size()>8u*1024u*1024u||
				review_signed_bridge_sig.size()!=512||
				!duplicate_review_original_owner_once(*probe->child,probe->original))return DispatcherProbeReply::denied;
		probe->bridge=review_signed_bridge;probe->bridge_sig=review_signed_bridge_sig;probe->review=true;
#ifdef TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED
		if(probe->main_review) print_line("TRENVOQ_REVIEW_HELPER_HANDLES_DUPLICATED");
#endif
	}
#endif
	auto &child=*probe->child->held;
	// The worker has independent heap ownership so even a canceled pending
	// kernel call can never dereference the owner's retired stack/resources.
	auto *task=new(std::nothrow) std::shared_ptr<SuspendedOwnedDispatcher::Impl::Exchange>(probe);
	if (!task) return DispatcherProbeReply::denied;
	if (ResumeThread(child.thread.h)!=1) { delete task; return DispatcherProbeReply::denied; }
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	++diagnostic_fixture_resumed;
#endif
	Pin worker;
	const auto thread=_beginthreadex(nullptr,0,SuspendedOwnedDispatcher::Impl::worker,task,0,nullptr);
	if (!thread) { delete task;return DispatcherProbeReply::denied; } // owned Job destructor kills exact child
	worker.h=reinterpret_cast<HANDLE>(thread);
	const ULONGLONG start=GetTickCount64();
	DWORD allowance=10000;
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	if(probe->canonical) {
		allowance=probe->main_review?40000:18000;
		const HANDLE phase[]={probe->canonical_offer_available.h,worker.h};
		const DWORD arrived=WaitForMultipleObjects(2,phase,FALSE,allowance);
		if(arrived==WAIT_OBJECT_0) {
			// Copy only after its producer signaled ownership; use the live
			// native app owner itself, not a pointer held by the asynchronous worker.
			bool accepted=repin_review_candidate_offer(*probe->child,probe->canonical_offer,probe->nonce);
			if(accepted&&ticket&&ticket_sig)
				accepted=prepare_review_main_job_suspended(*probe->child,*ticket,*ticket_sig)
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
					&&run_review_candidate_main_with_offline_scope(*probe->child)
#endif
					;
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
			if(accepted&&probe->pointer_review) {
				// Only after actual Main was observed from the exact process.
				// The helper receives query+synchronize only, no write/kill.
				auto &main=*child.review_main;
				HANDLE remote=nullptr;
				accepted=main.resumed&&main.offline&&main.offline->active()&&
						DuplicateHandle(GetCurrentProcess(),main.process.h,child.process.h,&remote,
							PROCESS_QUERY_LIMITED_INFORMATION|SYNCHRONIZE,FALSE,0);
				if(accepted) {
					const auto value=reinterpret_cast<ULONG_PTR>(remote);
					if(!value||value>0x7ffffffcu||(value&3u))accepted=false;
					auto &wire=probe->fixture_pointer_wire;
					std::memcpy(wire.data(),probe->dead_first_review?"TQMX":"TQMC",4);diagnostic_word(wire.data()+4,main.pid);
					diagnostic_word(wire.data()+8,main.birth.dwLowDateTime);
					diagnostic_word(wire.data()+12,main.birth.dwHighDateTime);
					for(std::size_t i=0;i<8;++i)wire[16+i]=uint8_t(std::uint64_t(value)>>(8*i));
					std::memcpy(wire.data()+24,probe->nonce.data(),probe->nonce.size());
					std::memcpy(wire.data()+56,probe->canonical_offer.data()+32,32);
				}
			}
#endif
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
			if(accepted&&probe->dead_first_review) {
				auto &main=*child.review_main;
				accepted=WaitForSingleObject(main.process.h,0)==WAIT_TIMEOUT&&
						TerminateJobObject(main.job.h,1)&&WaitForSingleObject(main.process.h,2000)==WAIT_OBJECT_0;
			}
#endif
			probe->canonical_approved.store(accepted);
			SetEvent(probe->canonical_reply.h);
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
			if(accepted&&probe->pointer_review&&!probe->dead_first_review) {
				const HANDLE ack[]={probe->fixture_pointer_committed.h,worker.h};
				const DWORD committed=WaitForMultipleObjects(2,ack,FALSE,5000);
				auto &main=*child.review_main;
				// Only our own separated one-PID candidate is stopped; keep
				// the helper and original scoped lease alive for restoration.
				const bool live=WaitForSingleObject(main.process.h,0)==WAIT_TIMEOUT;
				if(live)TerminateJobObject(main.job.h,1);
				const bool stopped=WaitForSingleObject(main.process.h,2000)==WAIT_OBJECT_0;
				if(committed==WAIT_OBJECT_0&&stopped)SetEvent(probe->fixture_pointer_restore.h);
				if(committed!=WAIT_OBJECT_0||!live||!stopped)probe->canonical_approved.store(false);
			}
#endif
		}
	}
#endif
	const auto elapsed=GetTickCount64()-start;
	if (elapsed>=allowance || WaitForSingleObject(worker.h,DWORD(allowance-elapsed))!=WAIT_OBJECT_0) {
		probe->canceled.store(true);
		TerminateJobObject(child.job.h,1);
		CancelSynchronousIo(worker.h);
		WaitForSingleObject(worker.h,2000);
		return DispatcherProbeReply::denied;
	}
	DWORD worker_result=1, child_result=1;
	FILETIME birth{}, exit{}, kernel{}, user{};
	const ULONGLONG spent=GetTickCount64()-start;
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	const bool observed=review?probe->review_closed.load():probe->parsed_only.load();
#else
	const bool observed=probe->parsed_only.load();
#endif
#if defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
	if(probe->main_review) {
		DWORD outcome=0xffffffffu, helper_exit=0xffffffffu;
		GetExitCodeThread(worker.h,&outcome);
		GetExitCodeProcess(child.process.h,&helper_exit);
		print_line(vformat("TRENVOQ_REVIEW_HELPER_RESULT worker=%d helper_exit=%d observed=%d",int64_t(outcome),int64_t(helper_exit),int(observed)));
	}
#endif
	if (spent>=allowance || !GetExitCodeThread(worker.h,&worker_result) || worker_result!=0 || !observed ||
			WaitForSingleObject(child.process.h,DWORD(allowance-spent))!=WAIT_OBJECT_0 ||
			!GetExitCodeProcess(child.process.h,&child_result) || child_result!=0 ||
			!GetProcessTimes(child.process.h,&birth,&exit,&kernel,&user) || CompareFileTime(&birth,&child.creation)!=0)
		return DispatcherProbeReply::denied;
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
	if(probe->canonical){
		if(!probe->canonical_approved.load())return DispatcherProbeReply::denied;
		if(!ticket)return DispatcherProbeReply::review_canonical_repinned;
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
		if(probe->dead_first_review)
			return probe->fixture_pointer_never_switched.load()?DispatcherProbeReply::review_private_dead_first_denied:DispatcherProbeReply::denied;
		return probe->fixture_pointer_restored.load()?DispatcherProbeReply::review_private_committed_rolled_back:DispatcherProbeReply::denied;
#else
		return DispatcherProbeReply::review_main_prepared_suspended;
#endif
	}
	if(review)return DispatcherProbeReply::review_stage_closed;
#endif
	return DispatcherProbeReply::parsed_only;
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
struct ExistingDispatcherOwnerLease::Impl {};
ExistingDispatcherOwnerLease::~ExistingDispatcherOwnerLease() = default;
struct SuspendedOwnedDispatcher::Impl {};
SuspendedOwnedDispatcher::~SuspendedOwnedDispatcher() = default;
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::create_suspended_existing_dispatcher_once() {return {};}
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::create_suspended_retained_cache_once() {return {};}
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::begin_retained_cache_custody_once(unsigned) {return {};}
#ifdef TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
std::unique_ptr<SuspendedOwnedDispatcher> SignedOwnerInventoryPins::exercise_retained_cache_bootstrap_for_fixture(unsigned) {return {};}
#endif
bool SignedOwnerInventoryPins::write_retained_cache_control_once(SuspendedOwnedDispatcher &,unsigned) {return false;}
bool SignedOwnerInventoryPins::issue_retained_cache_to_connected_helper_once(SuspendedOwnedDispatcher &,unsigned) {return false;}
std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::verify_retained_cache(
		const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
		const PackedByteArray &,const PackedByteArray &) { return {}; }

std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::verify_ordinary_retained_inputs(
		const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
		const PackedByteArray &,const PackedByteArray &,const owner_inventory::ApprovedOrdinaryTarget &) {return {};}
bool SignedOwnerInventoryPins::preview_signed_ordinary_offer(
		const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
		const PackedByteArray &,const PackedByteArray &,const String &) {return false;}
struct SignedOwnerInventoryPins::CacheSession {};
std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::confirm_ordinary_offer_custody(
		const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
		const PackedByteArray &,const PackedByteArray &,const String &) {return {};}
bool SignedOwnerInventoryPins::ordinary_session_live() const {return false;}
bool SignedOwnerInventoryPins::begin_managed_cache(const PackedByteArray &,const PackedByteArray &,const String &,const String &) {return false;}
int64_t SignedOwnerInventoryPins::managed_part_offset(const String &,int64_t) {return -1;}
bool SignedOwnerInventoryPins::append_managed_part(const String &,int64_t,int64_t,const PackedByteArray &) {return false;}
bool SignedOwnerInventoryPins::finish_managed_part(const String &,int64_t) {return false;}
bool SignedOwnerInventoryPins::close_managed_cache(bool) {return false;}
DispatcherProbeReply SignedOwnerInventoryPins::run_exact_owned_dispatcher_diagnostic_once() { return DispatcherProbeReply::denied; }
SignedOwnerInventoryPins::~SignedOwnerInventoryPins() = default;
std::unique_ptr<ExistingDispatcherOwnerLease> SignedOwnerInventoryPins::try_hold_existing_dispatcher_owner_lease() const { return {}; }
std::unique_ptr<SignedOwnerInventoryPins> SignedOwnerInventoryPins::verify(
		const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
		const PackedByteArray &,const PackedByteArray &) { return {}; }
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
bool ParentPins::materialize_then_discard_for_fixture() { return false; }
uint64_t fixture_dispatcher_attempt_counts() { return 0; }
uint32_t fixture_dispatcher_lease_status() { return 0xffffffffu; }
#endif
}
#endif
