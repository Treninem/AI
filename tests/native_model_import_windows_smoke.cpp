// Standalone disposable Windows Actions fixture only. No app/native binding,
// no model load, no caller paths, no actual GGUF weights, no network.
// Same-directory source-handle, no-replace rename and owned handle digest
// patterns adapted from ordinary_selector_writer.inc/owned_file_digest_io.h.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <windows.h>
#include <winternl.h>
#include <bcrypt.h>
#include <sddl.h>
#include <aclapi.h>
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <iostream>
#include <string>
#include <string_view>
#include <vector>
#include <utility>
#include <iterator>
#include <cwchar>

namespace {
constexpr uint64_t fixture_bytes=1024u*1024u+17u;
constexpr DWORD chunk_size=65536u;
constexpr char digest_a[]="fe96a00704f2ec47718c4ac53e12e137221d4c1b4771d1093415ee2c52555047";
constexpr char digest_b[]="79a3efb4ee404307a2b0553908af5cc61d26c5d57c28c0246e28b8ffa369a805";
constexpr char digest_c[]="a82fa68b2684a05120fa065b4a037826e38377bd197e0fdc6769073c9e7be400";
constexpr ULONG nt_open=1u,nt_create=2u,nt_opened=1u,nt_created=2u;
constexpr ULONG nt_not_found=0xc0000034u;
constexpr ULONG opt_write_through=0x00000002u,opt_sync=0x00000020u,opt_non_directory=0x00000040u,opt_open_reparse=0x00200000u;
struct Handle {
 HANDLE h=INVALID_HANDLE_VALUE;
 Handle()=default; explicit Handle(HANDLE value):h(value){}
 ~Handle(){reset();} Handle(const Handle&)=delete;Handle& operator=(const Handle&)=delete;
 Handle(Handle&& other) noexcept:h(other.h){other.h=INVALID_HANDLE_VALUE;}
 Handle& operator=(Handle&& other) noexcept {if(this!=&other){reset();h=other.h;other.h=INVALID_HANDLE_VALUE;}return *this;}
 bool valid()const{return h!=INVALID_HANDLE_VALUE && h!=nullptr;}
 void reset(){if(valid())CloseHandle(h);h=INVALID_HANDLE_VALUE;}
};
struct LocalPointer {void *p=nullptr;~LocalPointer(){if(p)LocalFree(p);}LocalPointer()=default;LocalPointer(const LocalPointer&)=delete;LocalPointer& operator=(const LocalPointer&)=delete;};
using NtOpen=NTSTATUS (NTAPI *)(PHANDLE,ACCESS_MASK,POBJECT_ATTRIBUTES,PIO_STATUS_BLOCK,PLARGE_INTEGER,ULONG,ULONG,ULONG,ULONG,PVOID,ULONG);
using NtSet=NTSTATUS (NTAPI *)(HANDLE,PIO_STATUS_BLOCK,PVOID,ULONG,FILE_INFORMATION_CLASS);

bool env_eq(const wchar_t* name,std::wstring_view want){std::array<wchar_t,256> b{};const DWORD n=GetEnvironmentVariableW(name,b.data(),DWORD(b.size()));return n>0&&n<DWORD(b.size())&&std::wstring_view(b.data(),n)==want;}
bool leaf_ok(std::wstring_view name){
 if(name.empty()||name.size()>64||name.front()==L'.'||name.back()==L'.')return false;
 for(const auto c:name)if(!((c>=L'a'&&c<=L'z')||(c>=L'0'&&c<=L'9')||c==L'-'||c==L'.'))return false;
 return name!=L"."&&name!=L"..";
}
bool same_file(const BY_HANDLE_FILE_INFORMATION&a,const BY_HANDLE_FILE_INFORMATION&b){return a.dwVolumeSerialNumber==b.dwVolumeSerialNumber&&a.nFileIndexHigh==b.nFileIndexHigh&&a.nFileIndexLow==b.nFileIndexLow;}
uint64_t size_of(const BY_HANDLE_FILE_INFORMATION &a){return (uint64_t(a.nFileSizeHigh)<<32)|uint64_t(a.nFileSizeLow);}
bool final_path(HANDLE h,DWORD volume,std::wstring& out){std::array<wchar_t,4096>b{};const DWORD n=GetFinalPathNameByHandleW(h,b.data(),DWORD(b.size()),FILE_NAME_NORMALIZED|volume);if(n==0||n>=DWORD(b.size()))return false;out.assign(b.data(),n);return true;}
bool ordinal_equal(std::wstring_view a,std::wstring_view b){return CompareStringOrdinal(a.data(),int(a.size()),b.data(),int(b.size()),TRUE)==CSTR_EQUAL;}
bool regular(HANDLE h,DWORD volume,BY_HANDLE_FILE_INFORMATION& info){
 return h&&h!=INVALID_HANDLE_VALUE&&GetFileType(h)==FILE_TYPE_DISK&&GetFileInformationByHandle(h,&info)!=0&&info.dwVolumeSerialNumber==volume&&
   (info.dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY))==0&&info.nNumberOfLinks==1;
}
bool directory(HANDLE h,DWORD volume,BY_HANDLE_FILE_INFORMATION& info){return h&&h!=INVALID_HANDLE_VALUE&&GetFileType(h)==FILE_TYPE_DISK&&GetFileInformationByHandle(h,&info)!=0&&info.dwVolumeSerialNumber==volume&&(info.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0&&(info.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)==0;}
bool default_stream_only(HANDLE h){
 alignas(FILE_STREAM_INFO) std::array<unsigned char,4096> b{};
 if(!GetFileInformationByHandleEx(h,FileStreamInfo,b.data(),DWORD(b.size())))return false;
 const auto *s=reinterpret_cast<const FILE_STREAM_INFO*>(b.data());
 constexpr std::wstring_view name=L"::$DATA";
 return s->NextEntryOffset==0&&s->StreamNameLength==name.size()*sizeof(wchar_t)&&std::wstring_view(s->StreamName,s->StreamNameLength/sizeof(wchar_t))==name;
}
struct Security {
 std::vector<unsigned char> token_data;
 LocalPointer sid_text,dir_sd,file_sd;
 PSID owner=nullptr;
 bool init(){
  Handle t;HANDLE raw=INVALID_HANDLE_VALUE;if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&raw))return false;t.reset();t.h=raw;DWORD need=0;
  GetTokenInformation(t.h,TokenUser,nullptr,0,&need);if(need==0||need>65536)return false;token_data.resize(need);
  if(!GetTokenInformation(t.h,TokenUser,token_data.data(),need,&need))return false;
  owner=reinterpret_cast<TOKEN_USER*>(token_data.data())->User.Sid;if(!IsValidSid(owner))return false;
  LPWSTR sid=nullptr;if(!ConvertSidToStringSidW(owner,&sid))return false;sid_text.p=sid;
  auto build=[&](bool dir,LocalPointer&out){std::wstring rule=L"O:";rule+=sid;rule+=dir?L"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;":L"D:P(A;;FA;;;SY)(A;;FA;;;";rule+=sid;rule+=L")";PSECURITY_DESCRIPTOR sd=nullptr;if(!ConvertStringSecurityDescriptorToSecurityDescriptorW(rule.c_str(),SDDL_REVISION_1,&sd,nullptr))return false;out.p=sd;return true;};
  return build(true,dir_sd)&&build(false,file_sd);
 }
 bool check(HANDLE h)const {
  PSID own=nullptr;PACL acl=nullptr;PSECURITY_DESCRIPTOR sd=nullptr;
  const DWORD rc=GetSecurityInfo(h,SE_FILE_OBJECT,OWNER_SECURITY_INFORMATION|DACL_SECURITY_INFORMATION,&own,nullptr,&acl,nullptr,&sd);LocalPointer cleanup;cleanup.p=sd;
  if(rc!=ERROR_SUCCESS||!own||!EqualSid(own,owner)||!acl)return false;
  SECURITY_DESCRIPTOR_CONTROL ctrl=0;DWORD rev=0;if(!GetSecurityDescriptorControl(sd,&ctrl,&rev)||(ctrl&SE_DACL_PROTECTED)==0)return false;
  ACL_SIZE_INFORMATION a{};if(!GetAclInformation(acl,&a,sizeof(a),AclSizeInformation)||a.AceCount!=2)return false;
  std::array<unsigned char,SECURITY_MAX_SID_SIZE> system{};DWORD len=DWORD(system.size());if(!CreateWellKnownSid(WinLocalSystemSid,nullptr,system.data(),&len))return false;
  bool current=false,sy=false;
  for(DWORD i=0;i<a.AceCount;++i){void* raw=nullptr;if(!GetAce(acl,i,&raw)||!raw)return false;const auto* ace=static_cast<const ACCESS_ALLOWED_ACE*>(raw);if(ace->Header.AceType!=ACCESS_ALLOWED_ACE_TYPE)return false;PSID sid=const_cast<DWORD*>(&ace->SidStart);if(!IsValidSid(sid))return false;if(EqualSid(sid,owner)){if(current)return false;current=true;}else if(EqualSid(sid,system.data())){if(sy)return false;sy=true;}else return false;}
  return current&&sy;
 }
};
struct Sha256 {
 BCRYPT_ALG_HANDLE alg=nullptr;BCRYPT_HASH_HANDLE hash=nullptr;std::vector<unsigned char> object;
 ~Sha256(){if(hash)BCryptDestroyHash(hash);if(alg)BCryptCloseAlgorithmProvider(alg,0);}
 bool init(){if(BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)!=0)return false;DWORD bytes=0,got=0;if(BCryptGetProperty(alg,BCRYPT_OBJECT_LENGTH,reinterpret_cast<PUCHAR>(&bytes),sizeof(bytes),&got,0)!=0||got!=sizeof(bytes)||bytes==0||bytes>65536)return false;object.resize(bytes);return BCryptCreateHash(alg,&hash,object.data(),bytes,nullptr,0,0)==0;}
 bool update(unsigned char* data,DWORD n){return hash&&BCryptHashData(hash,data,n,0)==0;}
 std::string finish(){std::array<unsigned char,32> data{};if(!hash||BCryptFinishHash(hash,data.data(),ULONG(data.size()),0)!=0)return {};constexpr char hex[]="0123456789abcdef";std::string out;out.reserve(64);for(auto b:data){out.push_back(hex[b>>4]);out.push_back(hex[b&15]);}return out;}
};
bool rewind_file(HANDLE h){LARGE_INTEGER z{};return SetFilePointerEx(h,z,nullptr,FILE_BEGIN)!=0;}
bool exact_digest(HANDLE h,uint64_t count,std::string&digest){
 if(count<4||!rewind_file(h))return false;Sha256 sha;if(!sha.init())return false;std::array<unsigned char,chunk_size> bytes{};uint64_t left=count;bool first=true;
 while(left){DWORD want=DWORD(std::min<uint64_t>(left,bytes.size())),got=0;if(!ReadFile(h,bytes.data(),want,&got,nullptr)||got!=want)return false;if(first){if(got<4||std::memcmp(bytes.data(),"GGUF",4)!=0)return false;first=false;}if(!sha.update(bytes.data(),got))return false;left-=got;}
 DWORD end=0;unsigned char extra=0;if(!ReadFile(h,&extra,1,&end,nullptr)||end!=0)return false;digest=sha.finish();return digest.size()==64;
}
struct Root {
 Security sec;std::vector<Handle> ancestors;Handle root;BY_HANDLE_FILE_INFORMATION id{};std::wstring path;
 NtOpen nt=nullptr;NtSet set_nt=nullptr;
 bool initialize(){
  if(!sec.init())return false;HMODULE dll=GetModuleHandleW(L"ntdll.dll");if(!dll)return false;const FARPROC proc=GetProcAddress(dll,"NtCreateFile");if(!proc)return false;static_assert(sizeof(nt)==sizeof(proc),"Windows function pointer size");std::memcpy(&nt,&proc,sizeof(nt));if(!nt)return false;
  const FARPROC set_proc=GetProcAddress(dll,"NtSetInformationFile");if(!set_proc)return false;static_assert(sizeof(set_nt)==sizeof(set_proc),"Windows function pointer size");std::memcpy(&set_nt,&set_proc,sizeof(set_nt));if(!set_nt)return false;
  std::array<wchar_t,4096> temp{};DWORD n=GetTempPathW(DWORD(temp.size()),temp.data());if(n==0||n>=DWORD(temp.size()))return false;
  std::wstring base(temp.data(),n);while(base.size()>3&&base.back()==L'\\')base.pop_back();if(base.size()<4||base[1]!=L':'||base[2]!=L'\\'||GetDriveTypeW(base.substr(0,3).c_str())!=DRIVE_FIXED)return false;
  std::wstring dos=L"\\\\?\\"+base.substr(0,3);DWORD volume=0;BY_HANDLE_FILE_INFORMATION parent{};
  // Retain every original ancestor, inspect every returned object. Benign
  // controlled fixture only; no claimed hostile same-user reparse race proof.
  auto open_dir=[&](const std::wstring& name,Handle& h){h=Handle(CreateFileW(name.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,nullptr));return h.valid()&&GetFileType(h.h)==FILE_TYPE_DISK&&GetFileInformationByHandle(h.h,&parent)&&(parent.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)==0&&(parent.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0;};
  Handle disk;if(!open_dir(dos,disk))return false;volume=parent.dwVolumeSerialNumber;wchar_t fs[16]{};DWORD serial=0;if(!GetVolumeInformationByHandleW(disk.h,nullptr,0,&serial,nullptr,nullptr,fs,DWORD(std::size(fs)))||serial!=volume||std::wstring_view(fs)!=L"NTFS")return false;ancestors.push_back(std::move(disk));
  std::wstring_view remain(base);remain.remove_prefix(3);
  while(!remain.empty()){
   size_t end=remain.find(L'\\');std::wstring_view leaf=remain.substr(0,end);if(leaf.empty()||leaf==L"."||leaf==L".."||leaf.back()==L'.'||leaf.back()==L' '||leaf.find_first_of(L"/:")!=std::wstring_view::npos)return false;
   if(dos.back()!=L'\\')dos+=L'\\';const std::wstring parent_prefix=dos;dos+=leaf;Handle h;
   if(!open_dir(dos,h)||parent.dwVolumeSerialNumber!=volume)return false;
   std::wstring canonical;if(!final_path(h.h,VOLUME_NAME_DOS,canonical)||canonical.size()<=parent_prefix.size()||!ordinal_equal(std::wstring_view(canonical).substr(0,parent_prefix.size()),parent_prefix))return false;
   const auto actual_leaf=std::wstring_view(canonical).substr(parent_prefix.size());
   if(actual_leaf.empty()||actual_leaf==L"."||actual_leaf==L".."||actual_leaf.find_first_of(L"/\\:")!=std::wstring_view::npos)return false;
   dos=std::move(canonical);ancestors.push_back(std::move(h));if(end==std::wstring_view::npos)break;remain.remove_prefix(end+1);
  }
  // Root created exactly once with random fixed-prefix name and protected ACL.
  std::array<unsigned char,16> random{};if(BCryptGenRandom(nullptr,random.data(),ULONG(random.size()),BCRYPT_USE_SYSTEM_PREFERRED_RNG)!=0)return false;
  constexpr wchar_t hex[]=L"0123456789abcdef";std::wstring name=L"trenvoq-native-import-fixture-";for(auto b:random){name.push_back(hex[b>>4]);name.push_back(hex[b&15]);}
  path=dos;if(path.back()!=L'\\')path+=L'\\';path+=name;SECURITY_ATTRIBUTES sa{};sa.nLength=sizeof(sa);sa.lpSecurityDescriptor=sec.dir_sd.p;sa.bInheritHandle=FALSE;
  if(!CreateDirectoryW(path.c_str(),&sa))return false;
  // Read/traverse pin avoids a second destination-directory open sharing
  // conflict. Keep FILE_SHARE_DELETE omitted, preserve root identity checks.
  root=Handle(CreateFileW(path.c_str(),FILE_TRAVERSE|FILE_READ_ATTRIBUTES|READ_CONTROL|SYNCHRONIZE,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,nullptr));
  std::wstring canonical;return root.valid()&&directory(root.h,volume,id)&&sec.check(root.h)&&final_path(root.h,VOLUME_NAME_DOS,canonical)&&ordinal_equal(canonical,path);
 }
 bool still_valid()const {BY_HANDLE_FILE_INFORMATION now{};std::wstring name;return directory(root.h,id.dwVolumeSerialNumber,now)&&same_file(id,now)&&sec.check(root.h)&&final_path(root.h,VOLUME_NAME_DOS,name)&&ordinal_equal(path,name);}
 std::wstring full(std::wstring_view leaf)const {return path+L"\\"+std::wstring(leaf);}
 NTSTATUS open(Handle&out,std::wstring_view name,bool create)const {
  if(!nt||!leaf_ok(name)||!still_valid())return static_cast<NTSTATUS>(0xc000000du);
  UNICODE_STRING str{};str.Buffer=const_cast<PWSTR>(name.data());str.Length=USHORT(name.size()*sizeof(wchar_t));str.MaximumLength=str.Length;
  OBJECT_ATTRIBUTES attr{};attr.Length=sizeof(attr);attr.RootDirectory=root.h;attr.ObjectName=&str;attr.SecurityDescriptor=create?sec.file_sd.p:nullptr;
  IO_STATUS_BLOCK io{};HANDLE raw=INVALID_HANDLE_VALUE;const auto access=ACCESS_MASK(FILE_GENERIC_READ|(create?(FILE_GENERIC_WRITE|DELETE):0u));
  NTSTATUS st=nt(&raw,access,&attr,&io,nullptr,FILE_ATTRIBUTE_NORMAL,create?0u:FILE_SHARE_READ,create?nt_create:nt_open,opt_sync|opt_non_directory|opt_open_reparse|(create?opt_write_through:0u),nullptr,0);
  if(raw&&raw!=INVALID_HANDLE_VALUE)out=Handle(raw);
  if(st==0&&(!out.valid()||io.Information!=(create?nt_created:nt_opened)))return static_cast<NTSTATUS>(0xc000000du);
  return st;
 }
};
struct Checked {Handle file;BY_HANDLE_FILE_INFORMATION info{};bool absent=false;bool exact=false;};
Checked inspect(const Root&r,std::wstring_view leaf,uint64_t bytes,std::string_view wanted){
 Checked c;const auto st=r.open(c.file,leaf,false);if(static_cast<ULONG>(st)==nt_not_found&&!c.file.valid()){c.absent=true;return c;}
 if(st!=0){std::cerr<<"DIAG inspect_ntstatus=0x"<<std::hex<<static_cast<ULONG>(st)<<std::dec<<"\n";return c;}
 if(!regular(c.file.h,r.id.dwVolumeSerialNumber,c.info)||!r.sec.check(c.file.h)||!default_stream_only(c.file.h)||size_of(c.info)!=bytes)return c;
 std::string hash;BY_HANDLE_FILE_INFORMATION again{};c.exact=exact_digest(c.file.h,bytes,hash)&&hash==wanted&&regular(c.file.h,r.id.dwVolumeSerialNumber,again)&&same_file(c.info,again)&&size_of(again)==bytes;return c;
}
bool create_blob(const Root&r,std::wstring_view leaf,unsigned char pattern,uint64_t bytes=fixture_bytes,bool magic=true){
 Handle h;if(r.open(h,leaf,true)!=0)return false;BY_HANDLE_FILE_INFORMATION info{};if(!regular(h.h,r.id.dwVolumeSerialNumber,info)||!r.sec.check(h.h)||!default_stream_only(h.h))return false;
 std::array<unsigned char,chunk_size>b{};b.fill(pattern);if(magic){b[0]='G';b[1]='G';b[2]='U';b[3]='F';}uint64_t left=bytes;bool first=true;
 while(left){const DWORD n=DWORD(std::min<uint64_t>(left,b.size()));DWORD written=0;if(!WriteFile(h.h,b.data(),n,&written,nullptr)||written!=n)return false;left-=n;if(first){b.fill(pattern);first=false;}}
 return FlushFileBuffers(h.h)!=0;
}
// Returns staged handle with exact SHA and exact bytes from the same held
// source. `cancel` leaves its exclusive owned orphan as a crash-like stage.
struct Staged {Handle file;BY_HANDLE_FILE_INFORMATION info{};bool exact=false;bool cancelled=false;};
Staged stage_copy(const Root&r,std::wstring_view inbox,std::wstring_view stage,uint64_t count,std::string_view expected,bool cancel=false){
 Staged s;Handle src;if(r.open(src,inbox,false)!=0)return s;BY_HANDLE_FILE_INFORMATION prior{};
 if(!regular(src.h,r.id.dwVolumeSerialNumber,prior)||!r.sec.check(src.h)||!default_stream_only(src.h)||size_of(prior)!=count||count<4)return s;
 if(r.open(s.file,stage,true)!=0||!regular(s.file.h,r.id.dwVolumeSerialNumber,s.info)||!r.sec.check(s.file.h)||!default_stream_only(s.file.h))return s;
 Sha256 sha;if(!sha.init())return s;std::array<unsigned char,chunk_size>b{};uint64_t left=count;bool first=true;unsigned chunks=0;
 while(left){if(cancel&&chunks==2){s.cancelled=true;FlushFileBuffers(s.file.h);return s;}const DWORD n=DWORD(std::min<uint64_t>(left,b.size()));DWORD got=0,written=0;if(!ReadFile(src.h,b.data(),n,&got,nullptr)||got!=n)return s;if(first&&std::memcmp(b.data(),"GGUF",4)!=0)return s;first=false;if(!sha.update(b.data(),got)||!WriteFile(s.file.h,b.data(),got,&written,nullptr)||written!=got)return s;left-=got;++chunks;}
 DWORD end=0;unsigned char extra=0;BY_HANDLE_FILE_INFORMATION again{};
 if(!ReadFile(src.h,&extra,1,&end,nullptr)||end!=0||sha.finish()!=expected||!regular(src.h,r.id.dwVolumeSerialNumber,again)||!same_file(prior,again)||size_of(again)!=count||!FlushFileBuffers(s.file.h))return s;
 std::string reread;BY_HANDLE_FILE_INFORMATION stage_after{};s.exact=exact_digest(s.file.h,count,reread)&&reread==expected&&regular(s.file.h,r.id.dwVolumeSerialNumber,stage_after)&&same_file(s.info,stage_after)&&size_of(stage_after)==count&&r.still_valid();return s;
}
enum class Publication {verified,already_exact,conflict,refused,uncertain};
Publication publish(const Root&r,Staged&s,std::wstring_view final,uint64_t bytes,std::string_view hash){
 if(!s.exact||!s.file.valid()||!leaf_ok(final)||!r.still_valid())return Publication::refused;
 // Native FileRenameInformation (10), same-directory simple basename
 // relative to the *source handle* as documented by Microsoft and used
 // by ordinary_selector_writer.inc. RootDirectory must be NULL for this
 // same-directory form; no pathname, move/copy fallback or overwrite.
 // The source is from the pinned root; independently verify its parent.
 std::wstring source_path; if(!r.set_nt||!final_path(s.file.h,VOLUME_NAME_DOS,source_path))return Publication::refused;
 const std::wstring prefix=r.path+L"\\";
 if(source_path.size()<=prefix.size()||!ordinal_equal(std::wstring_view(source_path).substr(0,prefix.size()),prefix)||!leaf_ok(std::wstring_view(source_path).substr(prefix.size())))return Publication::refused;
 struct Rename {BOOLEAN replace;HANDLE root;ULONG bytes;WCHAR name[72];} info{};
 static_assert(offsetof(Rename,root)==offsetof(FILE_RENAME_INFO,RootDirectory),"rename root ABI");
 static_assert(offsetof(Rename,bytes)==offsetof(FILE_RENAME_INFO,FileNameLength),"rename length ABI");
 static_assert(offsetof(Rename,name)==offsetof(FILE_RENAME_INFO,FileName),"rename name ABI");
 info.replace=FALSE;info.root=nullptr;info.bytes=ULONG(final.size()*sizeof(wchar_t));std::memcpy(info.name,final.data(),info.bytes);
 const ULONG request_bytes=ULONG(sizeof(FILE_RENAME_INFO))+info.bytes;
 if(request_bytes>sizeof(info))return Publication::refused;
 IO_STATUS_BLOCK io{};const NTSTATUS status=r.set_nt(s.file.h,&io,&info,request_bytes,static_cast<FILE_INFORMATION_CLASS>(10));
 std::cerr<<"DIAG rename_ntstatus=0x"<<std::hex<<static_cast<ULONG>(status)<<std::dec<<"\n";
 if(status!=0){
  // Only actual collision / denied or sharing failure, with independent
  // target inspection, can yield idempotence/conflict. Invalid parameter
  // or another unknown error is not proof of no-clobber publication.
  const ULONG code=static_cast<ULONG>(status);
  if(code!=0xc0000035u&&code!=0xc0000043u&&code!=0xc0000022u)return Publication::refused;
  const auto found=inspect(r,final,bytes,hash);return found.exact?Publication::already_exact:(!found.absent?Publication::conflict:Publication::refused);
 }
 // Publication occurred. No cleanup of final even if postcheck fails.
 if(!FlushFileBuffers(s.file.h)){const DWORD error=GetLastError();std::cerr<<"DIAG rename_flush_win32="<<error<<"\n";return Publication::uncertain;}
 BY_HANDLE_FILE_INFORMATION actual{};if(!regular(s.file.h,r.id.dwVolumeSerialNumber,actual)||!same_file(s.info,actual)){std::cerr<<"DIAG published_source_identity_failed\n";return Publication::uncertain;}
 std::wstring actual_path;if(!final_path(s.file.h,VOLUME_NAME_DOS,actual_path)||!ordinal_equal(actual_path,r.full(final)))return Publication::uncertain;
 s.file.reset();const auto final_file=inspect(r,final,bytes,hash);
 const bool same=same_file(actual,final_file.info),root_ok=r.still_valid();
 if(!final_file.exact||!same||!root_ok)std::cerr<<"DIAG publication_postcheck exact="<<final_file.exact<<" identity="<<same<<" root="<<root_ok<<"\n";
 return final_file.exact&&same&&root_ok?Publication::verified:Publication::uncertain;
}
#include "native_model_import_contract_experimental.h"
int failures=0,cases=0;
void check(bool yes,const char*name){++cases;std::cout<<(yes?"PASS ":"FAIL ")<<name<<"\n";if(!yes)++failures;}
}
int wmain(){
 if(!env_eq(L"GITHUB_ACTIONS",L"true")||!env_eq(L"TRENVOQ_NATIVE_IMPORT_FIXTURE",L"synthetic-private-temp-only")){std::cerr<<"REFUSED outside scoped disposable fixture\n";return 2;}
 Root r;if(!r.initialize()){std::cerr<<"REFUSED root initialization error="<<GetLastError()<<"\n";return 3;}
 check(r.still_valid(),"private_ntfs_temp_root_pinned");
 check(create_blob(r,L"default-sentinel.gguf",0x63),"create_synthetic_default_sentinel");
 check(create_blob(r,L"inbox-a.gguf",0x21)&&create_blob(r,L"inbox-b.gguf",0x42),"create_synthetic_fixed_inboxes");
 check(!create_blob(r,L"inbox-a.gguf",0x42)&&inspect(r,L"inbox-a.gguf",fixture_bytes,digest_a).exact,"exclusive_create_existing_refused_no_overwrite");
 auto before=inspect(r,L"default-sentinel.gguf",fixture_bytes,digest_c);check(before.exact,"default_initial_exact_handle");
 auto a=stage_copy(r,L"inbox-a.gguf",L"stage-a.part",fixture_bytes,digest_a);check(a.exact,"exact_streaming_stage_size_sha_magic");
 check(publish(r,a,L"model-a.gguf",fixture_bytes,digest_a)==Publication::verified,"atomic_no_replace_publish_a_postcheck");
 auto old=inspect(r,L"model-a.gguf",fixture_bytes,digest_a);check(old.exact,"published_a_exact_handle");
 auto b=stage_copy(r,L"inbox-b.gguf",L"stage-b.part",fixture_bytes,digest_b);check(b.exact&&publish(r,b,L"model-b.gguf",fixture_bytes,digest_b)==Publication::verified,"new_id_b_preserves_a");
 auto same=stage_copy(r,L"inbox-a.gguf",L"stage-same.part",fixture_bytes,digest_a);check(same.exact&&publish(r,same,L"model-a.gguf",fixture_bytes,digest_a)==Publication::already_exact,"no_replace_same_id_idempotent");
 auto conflict=stage_copy(r,L"inbox-b.gguf",L"stage-conflict.part",fixture_bytes,digest_b);check(conflict.exact&&publish(r,conflict,L"model-a.gguf",fixture_bytes,digest_b)==Publication::conflict,"no_replace_conflicting_id_refused");
 check(inspect(r,L"model-a.gguf",fixture_bytes,digest_a).exact&&same_file(old.info,inspect(r,L"model-a.gguf",fixture_bytes,digest_a).info),"old_id_bytes_and_identity_retained");
 // Actual race analogue: destination created after stage verified, before rename.
 auto race=stage_copy(r,L"inbox-a.gguf",L"stage-race.part",fixture_bytes,digest_a);check(race.exact&&inspect(r,L"race.gguf",fixture_bytes,digest_a).absent&&create_blob(r,L"race.gguf",0x42),"competing_destination_created_before_publish");
 check(publish(r,race,L"race.gguf",fixture_bytes,digest_a)==Publication::conflict&&inspect(r,L"race.gguf",fixture_bytes,digest_b).exact,"competing_destination_no_clobber");
 auto cancel=stage_copy(r,L"inbox-a.gguf",L"stage-cancel.part",fixture_bytes,digest_a,true);check(cancel.cancelled&&!cancel.exact,"cancel_mid_copy_no_publish");cancel.file.reset();
 Handle orphan;BY_HANDLE_FILE_INFORMATION orphan_id{};check(r.open(orphan,L"stage-cancel.part",false)==0&&regular(orphan.h,r.id.dwVolumeSerialNumber,orphan_id)&&size_of(orphan_id)==2u*uint64_t(chunk_size)&&inspect(r,L"cancelled.gguf",fixture_bytes,digest_a).absent,"cancel_orphan_retained_final_absent");
 auto badhash=stage_copy(r,L"inbox-a.gguf",L"stage-wrong-hash.part",fixture_bytes,digest_b);check(!badhash.exact,"wrong_sha_refused");
 check(create_blob(r,L"inbox-short.gguf",0x21,fixture_bytes-1)&&!stage_copy(r,L"inbox-short.gguf",L"stage-short.part",fixture_bytes,digest_a).exact,"wrong_size_refused");
 check(create_blob(r,L"inbox-magic.gguf",0x21,fixture_bytes,false)&&!stage_copy(r,L"inbox-magic.gguf",L"stage-magic.part",fixture_bytes,digest_a).exact,"wrong_magic_refused");
 // A hardlink is made within disposable fixture only, never on A/default.
 check(create_blob(r,L"link-source.gguf",0x21),"hardlink_fixture_source");
 const BOOL hardlink=CreateHardLinkW(r.full(L"hardlink.gguf").c_str(),r.full(L"link-source.gguf").c_str(),nullptr);
 if(!hardlink){const DWORD error=GetLastError();std::cerr<<"DIAG hardlink_win32="<<error<<"\n";}
 check(hardlink!=0,"hardlink_fixture_created");
 check(!inspect(r,L"hardlink.gguf",fixture_bytes,digest_a).exact&&!inspect(r,L"link-source.gguf",fixture_bytes,digest_a).exact,"hardlink_rejected_by_owned_handle");
 // Symlink points solely inside the fixture. Refuse to claim proof if OS
 // will not create the reparse object with its available privilege.
 BOOL link=CreateSymbolicLinkW(r.full(L"reparse.gguf").c_str(),r.full(L"inbox-a.gguf").c_str(),0x2u);
 if(!link)link=CreateSymbolicLinkW(r.full(L"reparse.gguf").c_str(),r.full(L"inbox-a.gguf").c_str(),0u);
 check(link!=FALSE,"reparse_fixture_created");
 if(link){Handle reparse(CreateFileW(r.full(L"reparse.gguf").c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr));BY_HANDLE_FILE_INFORMATION ri{};check(reparse.valid()&&GetFileInformationByHandle(reparse.h,&ri)&&(ri.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)!=0&&!inspect(r,L"reparse.gguf",fixture_bytes,digest_a).exact,"reparse_rejected_by_handle_no_follow");}
 else check(false,"reparse_rejected_by_handle_no_follow");
 check(inspect(r,L"inbox-a.gguf",fixture_bytes,digest_a).exact&&inspect(r,L"inbox-b.gguf",fixture_bytes,digest_b).exact,"inboxes_retained");
 auto after=inspect(r,L"default-sentinel.gguf",fixture_bytes,digest_c);check(after.exact&&same_file(before.info,after.info),"default_sentinel_unchanged");
 BY_HANDLE_FILE_INFORMATION orphan_after{};check(regular(orphan.h,r.id.dwVolumeSerialNumber,orphan_after)&&same_file(orphan_id,orphan_after)&&size_of(orphan_after)==2u*uint64_t(chunk_size),"orphan_identity_and_partial_bytes_retained");
 check(r.still_valid(),"root_identity_retained");

 // Production-like admission contract, still a test-only whitelist.
 using Registry=FixtureRegistryImport;using State=Registry::State;
 Registry disabled(r), registry(r,true);
 check(disabled.import_reviewed_id(L"fixture-alpha").state==State::disabled,"registry_disabled_by_default");
 check(registry.import_reviewed_id(L"bundled_default").state==State::unknown_id&&
       registry.import_reviewed_id(L"default-sentinel").state==State::unknown_id&&
       registry.import_reviewed_id(L"../fixture-alpha").state==State::unknown_id&&
       registry.import_reviewed_id(L"FIXTURE-ALPHA").state==State::unknown_id,"registry_reject_default_unknown_traversal_alias");
 check(create_blob(r,L"inbox-fixture-alpha.gguf",0x21)&&create_blob(r,L"inbox-fixture-beta.gguf",0x42),"registry_fixed_inboxes");
 auto admitted=registry.import_reviewed_id(L"fixture-alpha");
 check(admitted.state==State::verified&&admitted.reviewed_id()==L"fixture-alpha"&&admitted.held_exact(),"registry_reviewed_a_verified_held");
 auto a_exact=inspect(r,L"model-fixture-alpha.gguf",fixture_bytes,digest_a);
 check(a_exact.exact&&!create_blob(r,L"model-fixture-alpha.gguf",0x42),"registry_held_a_no_overwrite");
 auto repeat=registry.import_reviewed_id(L"fixture-alpha");
 check(repeat.state==State::already_verified&&repeat.held_exact()&&same_file(a_exact.info,inspect(r,L"model-fixture-alpha.gguf",fixture_bytes,digest_a).info),"registry_idempotent_exact_identity");
 auto admitted_b=registry.import_reviewed_id(L"fixture-beta");
 check(admitted_b.state==State::verified&&admitted_b.held_exact()&&admitted.held_exact(),"registry_independent_b_preserves_held_a");
 check(create_blob(r,L"inbox-fixture-conflict.gguf",0x21)&&create_blob(r,L"model-fixture-conflict.gguf",0x42),"registry_conflicting_destination_fixture");
 auto conflicting=inspect(r,L"model-fixture-conflict.gguf",fixture_bytes,digest_b);
 check(registry.import_reviewed_id(L"fixture-conflict").state==State::destination_conflict&&
       conflicting.exact&&same_file(conflicting.info,inspect(r,L"model-fixture-conflict.gguf",fixture_bytes,digest_b).info),"registry_conflicting_id_refused_retained");
 check(create_blob(r,L"inbox-fixture-cancel.gguf",0x21),"registry_cancel_fixture");
 auto stopped=registry.import_reviewed_id(L"fixture-cancel",Registry::FixtureCancellation::after_two_chunks);
 check(stopped.state==State::cancelled&&!stopped.held_exact()&&registry.fixture_cancel_orphan_retained(stopped),"registry_cancel_orphan_retained");
 auto resumed=registry.import_reviewed_id(L"fixture-cancel");
 check(resumed.state==State::verified&&resumed.held_exact(),"registry_fresh_attempt_no_orphan_promotion");
 check(create_blob(r,L"inbox-fixture-bad.gguf",0x42)&&registry.import_reviewed_id(L"fixture-bad").state==State::source_or_stage_rejected&&
       inspect(r,L"model-fixture-bad.gguf",fixture_bytes,digest_a).absent,"registry_wrong_sha_refused");
 check(registry.import_reviewed_id(L"fixture-missing").state==State::source_or_stage_rejected&&
       inspect(r,L"model-fixture-missing.gguf",fixture_bytes,digest_a).absent,"registry_missing_source_refused");
 BOOL registry_link=CreateSymbolicLinkW(r.full(L"inbox-fixture-reparse.gguf").c_str(),r.full(L"inbox-fixture-alpha.gguf").c_str(),0x2u);
 if(!registry_link)registry_link=CreateSymbolicLinkW(r.full(L"inbox-fixture-reparse.gguf").c_str(),r.full(L"inbox-fixture-alpha.gguf").c_str(),0u);
 check(registry_link&&registry.import_reviewed_id(L"fixture-reparse").state==State::source_or_stage_rejected&&
       inspect(r,L"model-fixture-reparse.gguf",fixture_bytes,digest_a).absent,"registry_reparse_source_refused");
 check(admitted.held_exact()&&admitted_b.held_exact()&&inspect(r,L"default-sentinel.gguf",fixture_bytes,digest_c).exact&&same_file(before.info,inspect(r,L"default-sentinel.gguf",fixture_bytes,digest_c).info),"registry_final_default_and_lease_retained");

 // Leave all synthetic bytes/orphans in unique disposable runner temp root.
 std::cout<<"NATIVE_STAGED_IMPORT_FIXTURE_"<<(failures?"FAIL":"PASS")<<" cases="<<cases<<" failures="<<failures<<" no_model=true no_app_activation=true hostile_parent_race_proven=false\n";
 return failures?1:0;
}
