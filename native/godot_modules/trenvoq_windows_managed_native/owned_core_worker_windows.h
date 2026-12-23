#ifndef TRENVOQ_OWNED_CORE_WORKER_WINDOWS_H
#define TRENVOQ_OWNED_CORE_WORKER_WINDOWS_H
// Internal C++ primitive only. Do not bind a generic executable/argv or
// caller-supplied PID/handle to ClassDB. The future product wrapper must
// derive the engine path from the existing signed app-owned core provider,
// and construct a fixed validated llama-server argv itself.
#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <string>
#include <vector>
#include <utility>
#include "owned_core_worker_commandline.h"
namespace trenvoq_core_worker {
class Handle final {
    HANDLE h_=nullptr;
public:
    Handle()=default;
    explicit Handle(HANDLE h):h_(h){}
    ~Handle(){reset();}
    Handle(const Handle&)=delete;Handle& operator=(const Handle&)=delete;
    Handle(Handle &&o) noexcept:h_(o.h_){o.h_=nullptr;}
    Handle& operator=(Handle &&o) noexcept {if(this!=&o){reset();h_=o.h_;o.h_=nullptr;}return *this;}
    bool valid()const{return h_&&h_!=INVALID_HANDLE_VALUE;}
    HANDLE get()const{return h_;}
    void reset(){if(valid())CloseHandle(h_);h_=nullptr;}
};
struct ImageIdentity {
    BY_HANDLE_FILE_INFORMATION id{};
    std::wstring canonical;
};
inline bool image_identity(HANDLE h,ImageIdentity &out) {
    if(!h||h==INVALID_HANDLE_VALUE||GetFileType(h)!=FILE_TYPE_DISK||!GetFileInformationByHandle(h,&out.id)||
       (out.id.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))||out.id.nNumberOfLinks!=1)return false;
    wchar_t path[32768]{};
    DWORD n=GetFinalPathNameByHandleW(h,path,32768,FILE_NAME_NORMALIZED|VOLUME_NAME_DOS);
    if(n==0||n>=32768)return false;
    out.canonical.assign(path,n);return true;
}
inline bool same_image(const ImageIdentity &a,const ImageIdentity &b) {
    return a.id.dwVolumeSerialNumber==b.id.dwVolumeSerialNumber && a.id.nFileIndexHigh==b.id.nFileIndexHigh &&
           a.id.nFileIndexLow==b.id.nFileIndexLow && a.canonical==b.canonical;
}
inline Handle pin_image(const std::wstring &path) {
    // Deny mutation/replacement while child is alive. Existing managed
    // provider also pins signed asset identity; no symlink leaf is accepted.
    return Handle(CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr));
}
inline bool get_birth(HANDLE process,FILETIME &birth) {
    FILETIME exit{},kernel{},user{};return GetProcessTimes(process,&birth,&exit,&kernel,&user)!=0;
}
class OwnedCoreWorker final {
    Handle process_,job_,image_;
    ImageIdentity identity_{};
    FILETIME birth_{};
    DWORD pid_=0;
    bool retiring_=false;
    bool clear_exited() {
        if(!process_.valid())return true;
        if(WaitForSingleObject(process_.get(),0)!=WAIT_OBJECT_0)return false;
        process_.reset();job_.reset();image_.reset();pid_=0;identity_={};birth_={};retiring_=false;return true;
    }
    // The only process handle in this object comes directly from our own
    // CreateProcessW. Retain even an unqualified suspended child until exit;
    // failure to query metadata cannot leak it or permit another launch.
    void discard_created() {
        if(process_.valid()){retiring_=TerminateProcess(process_.get(),1)!=0;WaitForSingleObject(process_.get(),1000);clear_exited();}
    }
public:
    enum class Retire { retired,pending,identity_failed };
    OwnedCoreWorker()=default;
    OwnedCoreWorker(const OwnedCoreWorker&)=delete;
    OwnedCoreWorker& operator=(const OwnedCoreWorker&)=delete;
    ~OwnedCoreWorker(){
        if(process_.valid())TerminateProcess(process_.get(),1);
        // Job was assigned while suspended; close only this private job,
        // even on abnormal application exit. No PID based termination.
        job_.reset();
        if(process_.valid())WaitForSingleObject(process_.get(),1000);
    }
    DWORD pid()const{return pid_;}
    bool live_identity()const {
        if(!process_.valid()||WaitForSingleObject(process_.get(),0)!=WAIT_TIMEOUT||GetProcessId(process_.get())!=pid_)return false;
        FILETIME birth{};
        if(!get_birth(process_.get(),birth)||CompareFileTime(&birth,&birth_)!=0)return false;
        wchar_t image_path[32768]{};DWORD n=32768;
        if(!QueryFullProcessImageNameW(process_.get(),0,image_path,&n)||n==0||n>=32768)return false;
        // During the worker lifetime the original pinned image cannot be
        // replaced. Reopen reported path only to prove its file identity.
        auto reported=pin_image(std::wstring(image_path,n));ImageIdentity actual{};
        return reported.valid()&&image_identity(reported.get(),actual)&&same_image(identity_,actual);
    }
    bool live_or_retiring()const {
        return process_.valid()&&WaitForSingleObject(process_.get(),0)!=WAIT_OBJECT_0;
    }
    // Internal trusted caller only. Caller must independently authorize and
    // pin exact executable/model before invoking, never forward user argv.
    bool launch(const std::wstring &trusted_exe,const std::vector<std::wstring> &fixed_args) {
        if(!clear_exited())return false;
        auto image=pin_image(trusted_exe);ImageIdentity identity{};
        if(!image.valid()||!image_identity(image.get(),identity))return false;
        std::wstring command;
        if(!commandline(identity.canonical,fixed_args,command))return false;
        Handle job(CreateJobObjectW(nullptr,nullptr));
        if(!job.valid())return false;
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
        limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if(!SetInformationJobObject(job.get(),JobObjectExtendedLimitInformation,&limits,sizeof(limits)))return false;
        STARTUPINFOW start{};start.cb=sizeof(start);PROCESS_INFORMATION pi{};
        // Explicit application path, no shell, no inherited handles; child
        // must not run user code until exact process/image/job identity verified.
        const auto separator=identity.canonical.find_last_of(L'\\');
        if(separator==std::wstring::npos)return false;
        const auto working=identity.canonical.substr(0,separator);
        if(!CreateProcessW(identity.canonical.c_str(),command.data(),nullptr,nullptr,FALSE,
                          CREATE_SUSPENDED|CREATE_NO_WINDOW,nullptr,working.c_str(),&start,&pi))return false;
        Handle thread(pi.hThread);
        process_=Handle(pi.hProcess);job_=std::move(job);image_=std::move(image);identity_=std::move(identity);pid_=pi.dwProcessId;
        if(!get_birth(process_.get(),birth_)||GetProcessId(process_.get())!=pid_||
           !AssignProcessToJobObject(job_.get(),process_.get())||!live_identity()||ResumeThread(thread.get())==DWORD(-1)) {
            discard_created();return false;
        }
        return true;
    }
    Retire retire(DWORD timeout_ms) {
        if(clear_exited())return Retire::retired;
        // Once retirement has begun, subsequent calls only wait on that
        // exact handle; image query may legitimately fail during exit.
        if(!retiring_) {
            if(!live_identity())return clear_exited()?Retire::retired:Retire::identity_failed;
            // Never open a process from its PID. Termination and wait refer
            // to the immutable handle acquired from CreateProcessW.
            if(!TerminateProcess(process_.get(),0))return clear_exited()?Retire::retired:Retire::pending;
            retiring_=true;
        }
        const DWORD bounded=timeout_ms>5000?5000:timeout_ms;
        if(WaitForSingleObject(process_.get(),bounded)==WAIT_OBJECT_0&&clear_exited())return Retire::retired;
        return Retire::pending;
    }
};
}
#endif // _WIN32
#endif
