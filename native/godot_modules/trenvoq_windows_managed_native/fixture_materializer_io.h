#ifndef TRENVOQ_WINDOWS_FIXTURE_MATERIALIZER_IO_H
#define TRENVOQ_WINDOWS_FIXTURE_MATERIALIZER_IO_H

// Test-only Win32 I/O shared by the Godot fixture and inexpensive native NTFS smoke.
#include "bootstrap_leaf_policy.h"
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winternl.h>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>

namespace trenvoq_fixture_materializer_io {
using namespace trenvoq_owned_bootstrap;
using NtCreate = NTSTATUS (NTAPI *)(PHANDLE, ACCESS_MASK, POBJECT_ATTRIBUTES, PIO_STATUS_BLOCK,
		PLARGE_INTEGER, ULONG, ULONG, ULONG, ULONG, PVOID, ULONG);
using NtSet = NTSTATUS (NTAPI *)(HANDLE, PIO_STATUS_BLOCK, PVOID, ULONG, FILE_INFORMATION_CLASS);
constexpr ACCESS_MASK kDeleteAccess = 0x00010000u;

enum class Step : unsigned {
	none=0, input=1, payload_hash=2, own_api=3, security_descriptor=4,
	parent_reopen=5, parent_identity=6, parent_case_acl=7, nonce=8,
	directory_create=9, directory_identity=10, directory_case_acl=11,
	image_create=12, image_identity=13, image_acl=14, initial_stream=15, write=16,
	flush_before_rename=17, rename=18, flush_after_rename=19,
	reopen=20, reopened_identity=21, reopened_stream_acl=22, reopened_digest=23,
	parent_recheck=24, image_cleanup=25, directory_cleanup=26,
	complete=27,
};

struct Diagnostic {
	Step step=Step::none;
	DWORD win32=0;
	ULONG native=0;
	ULONG_PTR information=0;
	Step cleanup_step=Step::none;
	DWORD cleanup_win32=0;
	void at(Step p_step) { step=p_step; win32=0; native=0; information=0; }
	void format(char (&out)[220]) const {
		std::snprintf(out,sizeof(out),
				"TRENVOQ_NATIVE_MATERIALIZER_PHASE step=%u win32=%lu ntstatus=0x%08lx io=%llu cleanup_step=%u cleanup_win32=%lu\n",
				unsigned(step),static_cast<unsigned long>(win32),static_cast<unsigned long>(native),
				static_cast<unsigned long long>(information),unsigned(cleanup_step),static_cast<unsigned long>(cleanup_win32));
	}
	void print() const { char out[220]{}; format(out); std::fputs(out,stderr); }
};

// These syscall shapes match the previously executed Godot fixture so the
// small probe identifies the failing boundary before any guessed change.
inline bool relative_open(NtCreate create,HANDLE &out,HANDLE parent,std::wstring_view leaf,
		bool directory,bool creating,PSECURITY_DESCRIPTOR security,Diagnostic &d) {
	if (!create || !allowed_materialization_leaf(leaf,directory,creating) || (creating && !security)) return false;
	UNICODE_STRING name{};
	name.Buffer=const_cast<PWSTR>(leaf.data());
	name.Length=USHORT(leaf.size()*sizeof(wchar_t));
	name.MaximumLength=name.Length;
	OBJECT_ATTRIBUTES attrs{};
	attrs.Length=sizeof(attrs);
	attrs.RootDirectory=parent;
	attrs.ObjectName=&name;
	attrs.Attributes=0x40;
	attrs.SecurityDescriptor=security;
	IO_STATUS_BLOCK io{};
	HANDLE file=INVALID_HANDLE_VALUE;
	const ACCESS_MASK access=directory?
			(FILE_ADD_FILE | FILE_LIST_DIRECTORY | FILE_TRAVERSE | FILE_READ_ATTRIBUTES | READ_CONTROL | kDeleteAccess | SYNCHRONIZE):
			(creating?(GENERIC_READ | GENERIC_WRITE | kDeleteAccess | READ_CONTROL | SYNCHRONIZE):(GENERIC_READ | READ_CONTROL | SYNCHRONIZE));
	const ULONG share=creating?FILE_SHARE_READ:(FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE);
	const ULONG options=0x00200020u|(directory?1u:0x40u);
	const NTSTATUS result=create(&file,access,&attrs,&io,nullptr,FILE_ATTRIBUTE_NORMAL,share,
			creating?2u:1u,options,nullptr,0);
	d.native=static_cast<ULONG>(result);
	d.information=io.Information;
	if (result!=0 || file==INVALID_HANDLE_VALUE || !file) {
		if (file && file!=INVALID_HANDLE_VALUE) CloseHandle(file);
		return false;
	}
	if (io.Information!=(creating?2u:1u)) {
		CloseHandle(file);
		return false;
	}
	out=file;
	return true;
}

inline bool reveal_rename(NtSet set,HANDLE file,HANDLE directory,Diagnostic &d) {
	if (!set || !allowed_materialization_leaf(helper_leaf,false,false)) return false;
	struct Rename {
		BOOLEAN replace;
		HANDLE root;
		ULONG length;
		WCHAR name[64];
	} args{};
	args.root=directory;
	args.length=ULONG(helper_leaf.size()*sizeof(wchar_t));
	std::memcpy(args.name,helper_leaf.data(),args.length);
	IO_STATUS_BLOCK io{};
	const NTSTATUS result=set(file,&io,&args,ULONG(offsetof(Rename,name)+args.length),
			static_cast<FILE_INFORMATION_CLASS>(10));
	d.native=static_cast<ULONG>(result);
	d.information=io.Information;
	return result==0;
}

inline bool discard_exact(HANDLE &file,Step cleanup,Diagnostic &d) {
	if (file==INVALID_HANDLE_VALUE) return true;
	FILE_DISPOSITION_INFO flag{};
	flag.DeleteFile=TRUE;
	const bool ok=SetFileInformationByHandle(file,FileDispositionInfo,&flag,sizeof(flag))!=0;
	if (!ok && d.cleanup_step==Step::none) { d.cleanup_step=cleanup; d.cleanup_win32=GetLastError(); }
	CloseHandle(file);
	file=INVALID_HANDLE_VALUE;
	return ok;
}

inline HANDLE reopen_exact_peer(HANDLE held,Diagnostic &d) {
	const HANDLE writer=ReOpenFile(held,FILE_ADD_SUBDIRECTORY|FILE_TRAVERSE|READ_CONTROL|FILE_READ_ATTRIBUTES|SYNCHRONIZE,
			FILE_SHARE_READ|FILE_SHARE_WRITE,FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT);
	if (writer==INVALID_HANDLE_VALUE) d.win32=GetLastError();
	return writer;
}

inline bool write_fixed(HANDLE file,const uint8_t *bytes,DWORD size,Diagnostic &d) {
	if (!bytes || size==0 || size>32u*1024*1024) return false;
	for (DWORD offset=0;offset<size;) {
		const DWORD need=size-offset<65536?size-offset:65536;
		DWORD written=0;
		if (!WriteFile(file,bytes+offset,need,&written,nullptr)) { d.win32=GetLastError(); return false; }
		if (written!=need) { d.information=written; return false; }
		offset+=written;
	}
	return true;
}

inline bool flush_exact(HANDLE file,Diagnostic &d) {
	if (FlushFileBuffers(file)) return true;
	d.win32=GetLastError();
	return false;
}

inline bool has_only_default_stream(HANDLE file,Diagnostic &d) {
	alignas(FILE_STREAM_INFO) unsigned char storage[4096]{};
	auto *info=reinterpret_cast<FILE_STREAM_INFO *>(storage);
	if (!GetFileInformationByHandleEx(file,FileStreamInfo,storage,sizeof(storage))) {
		d.win32=GetLastError();
		return false;
	}
	return info->NextEntryOffset==0 && info->StreamNameLength==7*sizeof(wchar_t) &&
			std::wstring_view(info->StreamName,7)==L"::$DATA";
}
} // namespace trenvoq_fixture_materializer_io

#endif
