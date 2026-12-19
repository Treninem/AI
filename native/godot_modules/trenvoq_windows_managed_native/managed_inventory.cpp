#include "managed_inventory.h"

#ifdef WINDOWS_ENABLED
#include "core/crypto/hashing_context.h"
#include "core/variant/array.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winternl.h>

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
	return result.size() == 32 ? result.hex_encode() : String();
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
#else
Dictionary trenvoq_managed_inventory::scan_own_install() { return Dictionary(); }
#endif
