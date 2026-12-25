#ifndef TRENVOQ_OWNED_CORE_WORKER_WINDOWS_P1_H
#define TRENVOQ_OWNED_CORE_WORKER_WINDOWS_P1_H
// Internal C++ primitive only. Do not bind a generic executable/argv or
// caller-supplied PID/handle to ClassDB. The future product wrapper must
// derive the engine path from the existing signed app-owned core provider,
// and construct a fixed validated llama-server argv itself.
#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "loopback_endpoint_windows.hpp"
#include <windows.h>
#include <cstdint>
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
// P1 diagnostic derivative of the previous primitive. Native job/root/endpoint
// evidence is retained until proven empty; no ClassDB/public/production binding.
struct RetirementTrace {
    const char* stage="none";
    p1::Evidence before{}, last{};
    p1::EndpointTrace endpoint{};
    DWORD terminate_error=0, job_error=0, raw_wait=0, wait_error=0;
    DWORD active=0, observations=0, owned_drains=0;
    int bind_error=0;
    bool root_matches=false, terminate_called=false, terminate_success=false;
};
class OwnedCoreWorker final {
    Handle process_,job_,image_;
    ImageIdentity identity_{};
    FILETIME birth_{};
    DWORD pid_=0;
    std::uint16_t port_=0;
    bool assigned_=false,retiring_=false,quarantine_=false;
    const p1::PriorEpoch prior_;
    unsigned starts_=0;
    p1::Evidence last_retired_{};
    mutable RetirementTrace trace_{};
    p1::Job job_state(HANDLE h) const {
        trace_.job_error=0;trace_.active=0;
        if(!h)return p1::Job::none;
        JOBOBJECT_BASIC_ACCOUNTING_INFORMATION a{};
        if(!QueryInformationJobObject(h,JobObjectBasicAccountingInformation,&a,static_cast<DWORD>(sizeof(a)),nullptr)){trace_.job_error=GetLastError();return p1::Job::unknown;}
        trace_.active=a.ActiveProcesses;
        return a.ActiveProcesses==0?p1::Job::empty:p1::Job::active;
    }
    bool retained_root_matches()const {
        if(!process_.valid()||GetProcessId(process_.get())!=pid_||pid_==0)return false;
        FILETIME b{};return get_birth(process_.get(),b)&&CompareFileTime(&b,&birth_)==0;
    }
    p1::Root root_state()const {
        if(!process_.valid())return p1::Root::none;
        if(!retained_root_matches())return p1::Root::unknown;
        const DWORD wait=WaitForSingleObject(process_.get(),0);
        if(wait==WAIT_OBJECT_0)return p1::Root::exited;
        if(wait==WAIT_TIMEOUT&&live_identity())return p1::Root::running;
        return p1::Root::unknown;
    }
    p1::Decision fault(){quarantine_=true;return p1::Decision::quarantined;}
    void clear_confirmed(const p1::Evidence &e){
        // Called only after root exit, private job zero and exact port-clear
        // evidence (including exclusive bind). Never on a root signal alone.
        last_retired_=e;
        process_.reset();job_.reset();image_.reset();pid_=0;port_=0;identity_={};birth_={};assigned_=false;retiring_=false;
    }
    void discard_created(){
        quarantine_=true;
        // Root may still be suspended and not assigned. Exact created handle
        // only; no PID lookup. Keep handles until destruction; no next launch.
        if(assigned_&&job_.valid())TerminateJobObject(job_.get(),1);
        else if(process_.valid())TerminateProcess(process_.get(),1);
        if(process_.valid())WaitForSingleObject(process_.get(),1000);
    }
public:
    explicit OwnedCoreWorker(p1::PriorEpoch prior=p1::PriorEpoch::isolated_fresh):quarantine_(prior==p1::PriorEpoch::unresolved),prior_(prior){}
    OwnedCoreWorker(const OwnedCoreWorker&)=delete;
    OwnedCoreWorker& operator=(const OwnedCoreWorker&)=delete;
    ~OwnedCoreWorker(){
        // Failure cleanup only: exact private job or exact unassigned child.
        // Destruction is NOT a synchronous retirement receipt. No new launch.
        if(assigned_&&job_.valid())TerminateJobObject(job_.get(),1);
        else if(process_.valid())TerminateProcess(process_.get(),1);
        if(process_.valid())WaitForSingleObject(process_.get(),1000);
        // KILL_ON_JOB_CLOSE remains last-resort cleanup for own descendants.
        job_.reset();
    }
    DWORD pid()const{return pid_;}
    unsigned starts()const{return starts_;}
    bool quarantined()const{return quarantine_;}
    bool retained()const{return process_.valid()||job_.valid();}
    p1::Evidence last_retired_receipt()const{return last_retired_;}
    RetirementTrace retirement_trace()const{return trace_;}
    bool root_exit_code(DWORD &out)const{return process_.valid()&&retained_root_matches()&&WaitForSingleObject(process_.get(),0)==WAIT_OBJECT_0&&GetExitCodeProcess(process_.get(),&out)!=0;}
    bool live_identity()const {
        if(!process_.valid()||WaitForSingleObject(process_.get(),0)!=WAIT_TIMEOUT||!retained_root_matches())return false;
        wchar_t image_path[32768]{};DWORD n=32768;
        if(!QueryFullProcessImageNameW(process_.get(),0,image_path,&n)||n==0||n>=32768)return false;
        auto reported=pin_image(std::wstring(image_path,n));ImageIdentity actual{};
        if(!reported.valid()||!image_identity(reported.get(),actual)||!same_image(identity_,actual))return false;
        BOOL member=FALSE;
        return assigned_&&job_.valid()&&IsProcessInJob(process_.get(),job_.get(),&member)!=0&&member!=FALSE;
    }
    bool matches_root_receipt(DWORD pid,const FILETIME&birth)const {
        // Read-only negative stale identity fixture; never use caller PID to
        // open, terminate, or replace a process.
        return pid==pid_&&retained_root_matches()&&CompareFileTime(&birth,&birth_)==0;
    }
    FILETIME root_birth()const{return birth_;}
    p1::Evidence inspect()const {
        const auto root=root_state();const auto job=job_state(job_.get());
        if(port_==0)return {root,job,p1::Endpoint::unknown,false};
        const auto endpoint=p1::observe_endpoint(port_,job_.get(),&trace_.endpoint);
        // A bind is needed only for a prospective empty decision. Never
        // conflate a running descendant/listener with a free endpoint.
        const bool empty=(root==p1::Root::exited&&job==p1::Job::empty)||(root==p1::Root::none&&job==p1::Job::none);
        trace_.bind_error=0;
        trace_.last={root,job,endpoint,empty&&endpoint==p1::Endpoint::clear&&p1::endpoint_clear_probe(port_,&trace_.bind_error)};
        ++trace_.observations;return trace_.last;
    }
    bool launch(const std::wstring &trusted_exe,const std::vector<std::wstring> &fixed_args,std::uint16_t port) {
        // Internal trusted fixture caller, never user-supplied path/argv/port.
        // A prior retained job requires explicit retirement; no implicit clear.
        if(quarantine_||prior_!=p1::PriorEpoch::isolated_fresh||retained()||port==0)return false;
        port_=port;
        const auto e=inspect();if(!p1::can_launch(prior_,quarantine_,e)){fault();return false;}
        auto image=pin_image(trusted_exe);ImageIdentity identity{};
        if(!image.valid()||!image_identity(image.get(),identity)){fault();return false;}
        std::wstring command;
        if(!commandline(identity.canonical,fixed_args,command)){fault();return false;}
        Handle job(CreateJobObjectW(nullptr,nullptr));
        if(!job.valid()){fault();return false;}
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
        limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if(!SetInformationJobObject(job.get(),JobObjectExtendedLimitInformation,&limits,static_cast<DWORD>(sizeof(limits)))){fault();return false;}
        STARTUPINFOW start{};start.cb=static_cast<DWORD>(sizeof(start));PROCESS_INFORMATION pi{};
        const auto separator=identity.canonical.find_last_of(L'\\');
        if(separator==std::wstring::npos){fault();return false;}
        const auto working=identity.canonical.substr(0,separator);
        // Reobserve immediately before create (not atomic port reservation).
        if(!p1::can_launch(prior_,quarantine_,inspect())){fault();return false;}
        if(!CreateProcessW(identity.canonical.c_str(),command.data(),nullptr,nullptr,FALSE,
                          CREATE_SUSPENDED|CREATE_NO_WINDOW,nullptr,working.c_str(),&start,&pi)){fault();return false;}
        ++starts_;last_retired_={};Handle thread(pi.hThread);
        process_=Handle(pi.hProcess);job_=std::move(job);image_=std::move(image);identity_=std::move(identity);pid_=pi.dwProcessId;
        if(!get_birth(process_.get(),birth_)||GetProcessId(process_.get())!=pid_){discard_created();return false;}
        assigned_=AssignProcessToJobObject(job_.get(),process_.get())!=0;
        if(!assigned_||!live_identity()||ResumeThread(thread.get())==DWORD(-1)){discard_created();return false;}
        return true;
    }
    // Observation-only bounded wait. A timeout is pending and retains all
    // authority; no process termination or new launch happens here.
    p1::Decision await_drained(DWORD timeout_ms) {
        if(quarantine_)return p1::Decision::quarantined;
        if(!retained())return fault();
        const ULONGLONG deadline=GetTickCount64()+static_cast<ULONGLONG>(timeout_ms>5000u?5000u:timeout_ms);
        do {
            if(retiring_){
                // After a successful exact-job termination request, wait on
                // held root/job handles first. While either still exits, do
                // not invent an endpoint status or grant a new launch.
                trace_.stage="post_terminate_root";trace_.root_matches=retained_root_matches();
                if(!trace_.root_matches)return fault();
                const DWORD wait=WaitForSingleObject(process_.get(),0);
                trace_.raw_wait=wait;trace_.wait_error=wait==WAIT_FAILED?GetLastError():0;
                trace_.stage="post_terminate_job";const auto job=job_state(job_.get());
                if((wait!=WAIT_OBJECT_0&&wait!=WAIT_TIMEOUT)||job==p1::Job::unknown||job==p1::Job::none)return fault();
                if(wait!=WAIT_OBJECT_0||job!=p1::Job::empty){
                    if(GetTickCount64()>=deadline)return p1::Decision::pending;
                    Sleep(10);continue;
                }
            }
            trace_.stage="await_inspect";const auto e=inspect();
            // The ordinary decision and admission policy remain untouched.
            // Only confirmed retirement can wait through the exact R2 state;
            // it is still forbidden to clear handles or start another worker.
            const bool expired=GetTickCount64()>=deadline;
            const auto d=p1::retirement_observation(e,retiring_,expired);
            if(d==p1::Decision::quarantined){
                const bool transient=p1::retirement_observation(e,retiring_,false)==p1::Decision::pending;
                trace_.stage=transient?"await_transient_deadline":"await_evidence_quarantine";return fault();
            }
            if(d==p1::Decision::confirmed_empty){clear_confirmed(e);return d;}
            if(retiring_&&e.root==p1::Root::exited&&e.job==p1::Job::empty&&e.endpoint==p1::Endpoint::owned&&!e.exclusive_bind)
                ++trace_.owned_drains;
            if(expired)return p1::Decision::pending;
            Sleep(10);
        } while(true);
    }
    p1::Decision retire(DWORD timeout_ms) {
        if(quarantine_)return p1::Decision::quarantined;
        if(!retained()||!assigned_||!job_.valid())return fault();
        if(retiring_)return await_drained(timeout_ms);
        trace_={};trace_.stage="retire_initial_inspect";const auto e=inspect();trace_.before=e;const auto d=p1::decide(e);
        if(d==p1::Decision::quarantined)return fault();
        if(d==p1::Decision::confirmed_empty){clear_confirmed(e);return d;}
        if(!retiring_){
            // Exact private job (all self-owned descendants), never a PID/name
            // and never a foreign endpoint owner. Retain the job handle until
            // ActiveProcesses=0 even after root signaled.
            trace_.stage="terminate_call";trace_.terminate_called=true;
            const BOOL terminated=TerminateJobObject(job_.get(),0);trace_.terminate_success=terminated!=FALSE;
            if(!terminated){trace_.terminate_error=GetLastError();return fault();}
            retiring_=true;
        }
        return await_drained(timeout_ms);
    }
};
} // namespace trenvoq_core_worker
#endif // _WIN32
#endif
