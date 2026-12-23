#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <cstring>
#include <cwchar>
#include <cstddef>
#include <iostream>
#include <string>
#include <vector>
#include <algorithm>
#include <exception>
struct H { HANDLE v; explicit H(HANDLE x=nullptr):v(x){} ~H(){if(ok())CloseHandle(v);} bool ok()const{return v&&v!=INVALID_HANDLE_VALUE;} H(const H&)=delete; H& operator=(const H&)=delete;};
static bool tokbuf(HANDLE t,TOKEN_INFORMATION_CLASS c,std::vector<BYTE>& b){DWORD n=0;GetTokenInformation(t,c,nullptr,0,&n);if(!n||n>65536)return false;b.resize(n);return GetTokenInformation(t,c,b.data(),n,&n)!=0;}
static bool admin_sid(BYTE* b,DWORD& n){return CreateWellKnownSid(WinBuiltinAdministratorsSid,nullptr,b,&n)!=0;}
static bool standard_effective(const char* label){
 HANDLE raw=nullptr;bool thread=OpenThreadToken(GetCurrentThread(),TOKEN_QUERY,TRUE,&raw)!=0;
 if(!thread){if(GetLastError()!=ERROR_NO_TOKEN||!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&raw)){std::cout<<label<<" token_query_failed\n";return false;}}
 H t(raw);BYTE admin[SECURITY_MAX_SID_SIZE];DWORD as=sizeof(admin);BOOL member=TRUE;TOKEN_ELEVATION elevation{};TOKEN_ELEVATION_TYPE type{};DWORD n=0;
 if(!admin_sid(admin,as)||!CheckTokenMembership(nullptr,admin,&member)||!GetTokenInformation(t.v,TokenElevation,&elevation,sizeof(elevation),&n)||!GetTokenInformation(t.v,TokenElevationType,&type,sizeof(type),&n))return false;
 std::vector<BYTE> il,user,pv;if(!tokbuf(t.v,TokenIntegrityLevel,il)||!tokbuf(t.v,TokenUser,user)||!tokbuf(t.v,TokenPrivileges,pv))return false;
 PSID ilsid=reinterpret_cast<TOKEN_MANDATORY_LABEL*>(il.data())->Label.Sid;PSID usid=reinterpret_cast<TOKEN_USER*>(user.data())->User.Sid;
 if(!IsValidSid(ilsid)||!IsValidSid(usid)||!*GetSidSubAuthorityCount(ilsid))return false;
 DWORD rid=*GetSidSubAuthority(ilsid,*GetSidSubAuthorityCount(ilsid)-1);bool system=IsWellKnownSid(usid,WinLocalSystemSid)||IsWellKnownSid(usid,WinLocalServiceSid)||IsWellKnownSid(usid,WinNetworkServiceSid);
 LUID change{};if(!LookupPrivilegeValueW(nullptr,L"SeChangeNotifyPrivilege",&change))return false;
 auto* p=reinterpret_cast<TOKEN_PRIVILEGES*>(pv.data());unsigned enabled=0,other=0;for(DWORD i=0;i<p->PrivilegeCount;++i){auto& a=p->Privileges[i];if(a.Attributes&SE_PRIVILEGE_ENABLED){++enabled;if(a.Luid.LowPart!=change.LowPart||a.Luid.HighPart!=change.HighPart)++other;}}
 bool safe=!member&&!elevation.TokenIsElevated&&rid<=SECURITY_MANDATORY_MEDIUM_RID&&!system&&other==0;
 std::cout<<label<<" thread="<<thread<<" admin_enabled="<<member<<" elevated="<<elevation.TokenIsElevated<<" elevation_type="<<int(type)<<" integrity_rid="<<rid<<" system_identity="<<system<<" enabled_privileges="<<enabled<<" other_enabled="<<other<<" standard="<<safe<<"\n";return safe;
}
struct Effective { bool impersonating=false; ~Effective(){if(impersonating&&!RevertToSelf())std::terminate();} bool make(){
 if(standard_effective("INITIAL_TOKEN"))return true;
 HANDLE a=nullptr;if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY|TOKEN_DUPLICATE,&a))return false;H t(a);TOKEN_ELEVATION_TYPE ty{};DWORD n=0;if(!GetTokenInformation(t.v,TokenElevationType,&ty,sizeof(ty),&n))return false;
 HANDLE candidate=nullptr;bool linked=false;
 if(ty==TokenElevationTypeFull){TOKEN_LINKED_TOKEN l{};if(GetTokenInformation(t.v,TokenLinkedToken,&l,sizeof(l),&n)){candidate=l.LinkedToken;linked=true;}}
 if(!candidate){BYTE sid[SECURITY_MAX_SID_SIZE];DWORD size=sizeof(sid);if(!admin_sid(sid,size))return false;SID_AND_ATTRIBUTES deny{sid,0};if(!CreateRestrictedToken(t.v,DISABLE_MAX_PRIVILEGE,1,&deny,0,nullptr,0,nullptr,&candidate))return false;}
 H restricted(candidate);HANDLE imp=nullptr;if(!DuplicateToken(restricted.v,SecurityImpersonation,&imp))return false;H it(imp);if(!SetThreadToken(nullptr,it.v))return false;impersonating=true;
 std::cout<<"FILTERED_TOKEN_KIND linked_limited="<<linked<<"\n";return standard_effective("EFFECTIVE_TOKEN");
 }};
struct Stamp { bool basic=false,usn_ok=false; DWORD usn_error=0,serial=0; FILE_ID_INFO id{}; LONGLONG size=0,mtime=0,change=0,usn=0; };
static bool same_id(const Stamp& a,const Stamp& b){return a.id.VolumeSerialNumber==b.id.VolumeSerialNumber&&std::memcmp(a.id.FileId.Identifier,b.id.FileId.Identifier,16)==0;}
static Stamp stamp(HANDLE h,const std::wstring& expected){
 Stamp s;FILE_BASIC_INFO b{};FILE_STANDARD_INFO d{};BY_HANDLE_FILE_INFORMATION old{};wchar_t final[32768]{};DWORD len=GetFinalPathNameByHandleW(h,final,32768,FILE_NAME_NORMALIZED|VOLUME_NAME_DOS);
 if(!len||len>=32768||_wcsicmp(final,(L"\\\\?\\"+expected).c_str())||!GetFileInformationByHandle(h,&old)||!GetFileInformationByHandleEx(h,FileIdInfo,&s.id,sizeof(s.id))||!GetFileInformationByHandleEx(h,FileBasicInfo,&b,sizeof(b))||!GetFileInformationByHandleEx(h,FileStandardInfo,&d,sizeof(d))||d.Directory||d.DeletePending||d.NumberOfLinks!=1||(b.FileAttributes&FILE_ATTRIBUTE_REPARSE_POINT))return s;
 s.basic=true;s.serial=old.dwVolumeSerialNumber;s.size=d.EndOfFile.QuadPart;s.mtime=b.LastWriteTime.QuadPart;s.change=b.ChangeTime.QuadPart;
 READ_FILE_USN_DATA in{};in.MinMajorVersion=2;in.MaxMajorVersion=3;alignas(8) BYTE out[4096]{};DWORD got=0;
 if(!DeviceIoControl(h,FSCTL_READ_FILE_USN_DATA,&in,sizeof(in),out,sizeof(out),&got,nullptr)){s.usn_error=GetLastError();return s;}
 if(got<8){s.usn_error=ERROR_INVALID_DATA;return s;}DWORD record=0;WORD major=0;std::memcpy(&record,out,4);std::memcpy(&major,out+4,2);if(record>got||record<8){s.usn_error=ERROR_INVALID_DATA;return s;}
 if(major==2&&record>=offsetof(USN_RECORD_V2,FileName)){auto* u=reinterpret_cast<const USN_RECORD_V2*>(out);ULONGLONG fr=(ULONGLONG(old.nFileIndexHigh)<<32)|old.nFileIndexLow;if(u->FileReferenceNumber==fr){s.usn=u->Usn;s.usn_ok=s.usn>0;}}
 if(major==3&&record>=offsetof(USN_RECORD_V3,FileName)){auto* u=reinterpret_cast<const USN_RECORD_V3*>(out);if(!std::memcmp(u->FileReferenceNumber.Identifier,s.id.FileId.Identifier,16)){s.usn=u->Usn;s.usn_ok=s.usn>0;}}
 if(!s.usn_ok)s.usn_error=ERROR_INVALID_DATA;return s;
}
struct Journal {bool ok=false;DWORD error=0;USN_JOURNAL_DATA_V0 data{};};
static Journal journal(const std::wstring& path,DWORD expected_serial){
 Journal j;wchar_t root[MAX_PATH]{},fs[32]{};DWORD serial=0;
 if(!GetVolumePathNameW(path.c_str(),root,MAX_PATH)||wcslen(root)!=3||root[1]!=L':'||root[2]!=L'\\'||GetDriveTypeW(root)!=DRIVE_FIXED||!GetVolumeInformationW(root,nullptr,0,&serial,nullptr,nullptr,fs,32)||serial!=expected_serial||_wcsicmp(fs,L"NTFS")){j.error=ERROR_NOT_SUPPORTED;return j;}
 std::wstring name=L"\\\\.\\"+std::wstring(root,2);
 // Metadata-only volume handle, no GENERIC_READ/WRITE, no raw ReadFile.
 H h(CreateFileW(name.c_str(),0,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,0,nullptr));if(!h.ok()){j.error=GetLastError();return j;}
 alignas(8) BYTE out[256]{};DWORD got=0;if(!DeviceIoControl(h.v,FSCTL_QUERY_USN_JOURNAL,nullptr,0,out,sizeof(out),&got,nullptr)){j.error=GetLastError();return j;}
 if(got<sizeof(j.data)){j.error=ERROR_INVALID_DATA;return j;}std::memcpy(&j.data,out,sizeof(j.data));j.ok=j.data.UsnJournalID!=0&&j.data.NextUsn>0;if(!j.ok)j.error=ERROR_INVALID_DATA;return j;
}
static bool valid_usn(const Stamp& s,const Journal& j){return s.usn_ok&&j.ok&&s.usn>=j.data.FirstUsn&&s.usn>=j.data.LowestValidUsn&&s.usn<j.data.NextUsn;}
static HANDLE open_file(const std::wstring& p,DWORD access,DWORD share){return CreateFileW(p.c_str(),access,share,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);}
static bool read_exact(HANDLE h,const std::string& expected){char b[128]{};DWORD n=0;return ReadFile(h,b,DWORD(expected.size()+1),&n,nullptr)&&n==expected.size()&&std::memcmp(b,expected.data(),n)==0;}
static bool allowed_before(const std::wstring& p,DWORD access){H h(open_file(p,access,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE));return h.ok();}
static bool sharing_denied(const std::wstring& p,DWORD access){H h(open_file(p,access,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE));if(h.ok())return false;return GetLastError()==ERROR_SHARING_VIOLATION;}
static bool initial_write(const std::wstring& p,const std::string& content){H h(CreateFileW(p.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT,nullptr));DWORD n=0;return h.ok()&&WriteFile(h.v,content.data(),DWORD(content.size()),&n,nullptr)&&n==content.size()&&FlushFileBuffers(h.v);}
static bool mutate(const std::wstring& p,const std::string& content,LONGLONG original_mtime){H h(open_file(p,GENERIC_WRITE,FILE_SHARE_READ));if(!h.ok())return false;DWORD n=0;ULARGE_INTEGER value{};value.QuadPart=static_cast<ULONGLONG>(original_mtime);FILETIME time{value.LowPart,value.HighPart};return WriteFile(h.v,content.data(),DWORD(content.size()),&n,nullptr)&&n==content.size()&&FlushFileBuffers(h.v)&&SetFileTime(h.v,nullptr,nullptr,&time);}
static void report(const char* tag,const Stamp& s,const Journal& j){std::cout<<tag<<" file_info="<<s.basic<<" size="<<s.size<<" mtime="<<s.mtime<<" change="<<s.change<<" usn_ok="<<s.usn_ok<<" usn="<<s.usn<<" usn_error="<<s.usn_error<<" journal_ok="<<j.ok<<" journal_error="<<j.error<<" record_valid="<<valid_usn(s,j)<<"\n";}
int wmain(){
 wchar_t actions[16]{},temp[32768]{};DWORD n=GetEnvironmentVariableW(L"RUNNER_TEMP",temp,32768);if(GetEnvironmentVariableW(L"GITHUB_ACTIONS",actions,16)!=4||wcscmp(actions,L"true")||!n||n>=32768||n<3||temp[1]!=L':'||temp[2]!=L'\\')return 2;
 std::wstring dir=temp;while(dir.size()>3&&dir.back()==L'\\')dir.pop_back();dir+=L"\\trenvoq-knowledge-identity-dev";
 if(!CreateDirectoryW(dir.c_str(),nullptr))return 3;std::wstring path=dir+L"\\knowledge.jsonl";std::string a="fixture-alpha\n",b="fixture-bravo\n",c="fixture-charl\n";if(a.size()!=b.size()||b.size()!=c.size()||!initial_write(path,a))return 4;
 Effective effective;if(!effective.make()){std::cout<<"STANDARD_CAPABILITY_UNPROVED identity_enabled=0\n";return 0;}
 bool before_write=allowed_before(path,GENERIC_WRITE),before_delete=allowed_before(path,DELETE);Stamp first;Journal j1;bool read1=false,deny_write=false,deny_delete=false;Stamp stable;
 {H lease(open_file(path,GENERIC_READ,FILE_SHARE_READ));if(lease.ok()){first=stamp(lease.v,path);read1=read_exact(lease.v,a);deny_write=sharing_denied(path,GENERIC_WRITE);deny_delete=sharing_denied(path,DELETE);if(first.basic)j1=journal(path,first.serial);stable=stamp(lease.v,path);}}
 report("INITIAL",first,j1);bool unchanged=stable.basic&&same_id(first,stable)&&first.size==stable.size&&first.mtime==stable.mtime&&first.change==stable.change&&first.usn_ok==stable.usn_ok&&first.usn==stable.usn;std::cout<<"LEASE before_write="<<before_write<<" before_delete="<<before_delete<<" read="<<read1<<" denied_write="<<deny_write<<" denied_delete="<<deny_delete<<" stable_stamp="<<unchanged<<"\n";
 if(!first.basic||!before_write||!before_delete||!read1||!deny_write||!deny_delete||!unchanged){std::cout<<"LEASE_CAPABILITY_UNPROVED identity_enabled=0\n";return 0;}
 Sleep(30);if(!mutate(path,b,first.mtime)){std::cout<<"MUTATION_FIXTURE_FAILED identity_enabled=0\n";return 0;}
 Stamp next;Journal j2;bool read2=false;
 {H lease(open_file(path,GENERIC_READ,FILE_SHARE_READ));if(lease.ok()){next=stamp(lease.v,path);read2=read_exact(lease.v,b);if(next.basic)j2=journal(path,next.serial);}}
 report("MUTATED",next,j2);bool retained=next.basic&&same_id(first,next)&&first.size==next.size&&first.mtime==next.mtime&&read2;bool change_advanced=next.basic&&next.change>first.change;bool usn_advanced=first.usn_ok&&next.usn_ok&&next.usn>first.usn;bool same_journal=j1.ok&&j2.ok&&j1.data.UsnJournalID==j2.data.UsnJournalID;
 bool proof=retained&&change_advanced&&usn_advanced&&same_journal&&valid_usn(first,j1)&&valid_usn(next,j2)&&valid_usn(first,j2);
 std::cout<<"SAME_SIZE_MTIME_EDIT same_identity_and_size_mtime="<<retained<<" change_advanced="<<change_advanced<<" usn_advanced="<<usn_advanced<<" same_journal="<<same_journal<<"\n";
 Sleep(30);if(!mutate(path,c,first.mtime)){std::cout<<"SECOND_MUTATION_FIXTURE_FAILED identity_enabled=0\n";return 0;}
 Stamp third;Journal j3;bool read3=false;
 {H lease(open_file(path,GENERIC_READ,FILE_SHARE_READ));if(lease.ok()){third=stamp(lease.v,path);read3=read_exact(lease.v,c);if(third.basic)j3=journal(path,third.serial);}}
 report("MUTATED_AGAIN",third,j3);
 bool repeat=third.basic&&same_id(first,third)&&first.size==third.size&&first.mtime==third.mtime&&read3&&third.change>next.change&&next.usn_ok&&third.usn_ok&&third.usn>next.usn&&j3.ok&&same_journal&&j3.data.UsnJournalID==j2.data.UsnJournalID&&valid_usn(next,j3)&&valid_usn(third,j3);
 std::cout<<"SECOND_EDIT strict_repeat="<<repeat<<"\n";
 std::cout<<"TRENVOQ_KNOWLEDGE_IDENTITY_DEV_COMPLETE standard=1 capability="<<(proof&&repeat)<<" identity_enabled=0\n";return 0;
}
