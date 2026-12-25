#if !defined(_WIN32)
#error Windows diagnostic fixture only
#endif
#include "owned_core_worker_windows_p1.h" // exact tested R3 source, unmodified
#include "journal_policy.hpp"
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
using trenvoq_core_worker::Handle;
using trenvoq_core_worker::OwnedCoreWorker;
using p2::Kind;
namespace {
constexpr DWORD wait_ms=5000;
void req(bool v,const char* why){if(!v)throw std::runtime_error(why);}
std::wstring self(){
    wchar_t path[32768]{};const DWORD n=GetModuleFileNameW(nullptr,path,32768);
    req(n>0&&n<32768,"self image");return std::wstring(path,n);
}
std::wstring fixture_path(const std::wstring& leaf){
    const auto exe=self();const auto split=exe.find_last_of(L'\\');
    req(split!=std::wstring::npos,"fixture directory");return exe.substr(0,split+1)+leaf;
}
std::uint16_t port_value(const std::wstring&s){
    if(s.empty()||s.size()>5)return 0;
    unsigned n=0;
    for(const wchar_t c:s){if(c<L'0'||c>L'9')return 0;n=n*10u+static_cast<unsigned>(c-L'0');}
    return n>0&&n<=65535u?static_cast<std::uint16_t>(n):0;
}
std::uint16_t fresh_port(){
    auto s=p1::exclusive_loopback_bind(0);req(s.valid(),"ephemeral bind");
    const auto p=p1::bound_port(s);s.reset();req(p!=0&&p1::endpoint_clear_probe(p),"fresh clear");return p;
}
bool file_plain(HANDLE h){
    BY_HANDLE_FILE_INFORMATION b{};
    return h&&h!=INVALID_HANDLE_VALUE&&GetFileType(h)==FILE_TYPE_DISK&&GetFileInformationByHandle(h,&b)!=0&&
        b.nNumberOfLinks==1&&(b.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))==0;
}
bool write_exact(HANDLE h,const void* bytes,DWORD count){
    DWORD wrote=0;return WriteFile(h,bytes,count,&wrote,nullptr)!=0&&wrote==count&&FlushFileBuffers(h)!=0;
}
bool read_exact(HANDLE h,void* bytes,DWORD count){
    DWORD read=0;return ReadFile(h,bytes,count,&read,nullptr)!=0&&read==count;
}
class Journal final {
    Handle h_;
    p2::State state_{};
    bool healthy_=false;
public:
    explicit Journal(const std::wstring& path,bool create=false){
        h_=Handle(CreateFileW(path.c_str(),GENERIC_READ|GENERIC_WRITE,0,nullptr,
                             create?CREATE_NEW:OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_WRITE_THROUGH,nullptr));
        if(!h_.valid()||!file_plain(h_.get()))return;
        LARGE_INTEGER size{};
        if(!GetFileSizeEx(h_.get(),&size)||size.QuadPart<0)return;
        if(create){
            if(size.QuadPart!=0)return;
            healthy_=true;
            if(!record({Kind::header,1,p2::magic}))healthy_=false;
            return;
        }
        const auto n=static_cast<p2::U>(size.QuadPart);
        if(n==0||n%p2::width!=0||n>p2::max_records*p2::width)return;
        for(p2::U i=0;i<n/p2::width;++i){
            p2::Bytes bytes{};p2::Event e{};
            if(!read_exact(h_.get(),bytes.data(),static_cast<DWORD>(bytes.size()))||
               !p2::decode(bytes,e)||!state_.apply(e))return;
        }
        healthy_=state_.initialized;
    }
    Journal(const Journal&)=delete;Journal& operator=(const Journal&)=delete;
    bool valid()const{return healthy_;}
    const p2::State& state()const{return state_;}
    bool record(const p2::Event&e){
        if(!healthy_)return false;
        p2::State next=state_;if(!next.apply(e))return false;
        const auto bytes=p2::encode(e);LARGE_INTEGER zero{};
        if(!SetFilePointerEx(h_.get(),zero,nullptr,FILE_END)||!write_exact(h_.get(),bytes.data(),static_cast<DWORD>(bytes.size()))){
            healthy_=false;return false; // unknown write; never retry on this host
        }
        state_=std::move(next);return true;
    }
    bool claim(){
        if(!healthy_||!state_.can_open())return false;
        auto e=p2::transition(state_,Kind::open);e.epoch=e.seq;return record(e);
    }
    bool prepare(){return record(p2::operation(state_,Kind::prepared,7,8,9,0,11,state_.seq+1));}
    bool next_op(Kind kind){
        if(state_.ops.empty())return false;
        const auto& old=state_.ops.back();
        return record(p2::operation(state_,kind,old.principal,old.chat,old.root,old.ordinal,old.digest,old.ticket));
    }
    bool clean_no_launch_fixture(){
        // Harness-only path used exclusively by synthetic no-worker child.
        // No R3 receipt is asserted. Product must independently prove no launch.
        return record(p2::transition(state_,Kind::clean));
    }
};
std::wstring db(const std::wstring& stage){return fixture_path(L"p2-"+stage+L".bin");}
std::wstring marker(const std::wstring& stage){return fixture_path(L"p2-"+stage+L".effect");}
bool exists(const std::wstring& path){return GetFileAttributesW(path.c_str())!=INVALID_FILE_ATTRIBUTES;}
void mark_file(const std::wstring& path){
    Handle h(CreateFileW(path.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,
                        FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_WRITE_THROUGH,nullptr));
    const char c='X';req(h.valid()&&file_plain(h.get())&&write_exact(h.get(),&c,1),"fixture effect marker");
}
void provision(const std::wstring& stage){
    Journal j(db(stage),true);req(j.valid()&&j.state().can_open(),"explicit fresh journal");
}
Handle spawn(const std::vector<std::wstring>& args){
    const auto exe=self();std::wstring cmd;
    req(trenvoq_core_worker::commandline(exe,args,cmd),"fixed fixture argv");
    STARTUPINFOW st{};st.cb=static_cast<DWORD>(sizeof(st));PROCESS_INFORMATION pi{};
    req(CreateProcessW(exe.c_str(),cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,nullptr,&st,&pi)!=0,"fixture child start");
    Handle thread(pi.hThread);return Handle(pi.hProcess);
}
void wait_exit(const Handle& p,DWORD expected){
    const DWORD wait=WaitForSingleObject(p.get(),10000);
    if(wait!=WAIT_OBJECT_0){
        // Only the exact created child handle, not PID/name or foreign peer.
        if(wait==WAIT_TIMEOUT){TerminateProcess(p.get(),90);WaitForSingleObject(p.get(),1000);}
        throw std::runtime_error("fixture child deadline");
    }
    DWORD code=0;req(GetExitCodeProcess(p.get(),&code)!=0&&code==expected,"fixture child unexpected exit");
}
const std::vector<std::wstring> stages={L"dirty",L"prepared",L"consumed",L"effect",L"completed",L"clean"};
bool known_stage(const std::wstring&s){for(const auto&t:stages)if(t==s)return true;return s==L"workercrash"||s==L"workerretire";}
void await_marker(const std::wstring& path){
    const ULONGLONG deadline=GetTickCount64()+wait_ms;
    do{if(exists(path))return;Sleep(10);}while(GetTickCount64()<deadline);
    throw std::runtime_error("marker timeout");
}
bool await_owned(OwnedCoreWorker&w,p1::Root root){
    const ULONGLONG deadline=GetTickCount64()+wait_ms;
    do{const auto e=w.inspect();if(e.root==root&&e.job==p1::Job::active&&e.endpoint==p1::Endpoint::owned)return true;Sleep(10);}while(GetTickCount64()<deadline);
    return false;
}
bool exact_retirement(const OwnedCoreWorker&w){
    const auto e=w.last_retired_receipt();
    return e.root==p1::Root::exited&&e.job==p1::Job::empty&&e.endpoint==p1::Endpoint::clear&&e.exclusive_bind&&!w.retained();
}
void crash_boundary(const std::wstring& stage){
    Journal j(db(stage));req(j.claim(),"child durable dirty claim");
    if(stage==L"dirty")ExitProcess(79);
    req(j.prepare(),"child durable prepare");
    if(stage==L"prepared")ExitProcess(79);
    req(j.next_op(Kind::consumed),"child durable consume");
    if(stage==L"consumed")ExitProcess(79);
    mark_file(marker(stage));
    if(stage==L"effect")ExitProcess(79);
    req(j.next_op(Kind::complete),"child durable completion");
    if(stage==L"completed")ExitProcess(79);
    req(stage==L"clean"&&j.clean_no_launch_fixture(),"child clean no-worker fixture");
    ExitProcess(79); // deliberately skips all automatic C++ destructors
}
void worker_crash(std::uint16_t port){
    Journal j(db(L"workercrash"));req(j.claim(),"worker host dirty");
    auto intent=p2::transition(j.state(),Kind::spawn_intent);intent.generation=intent.seq;
    req(j.record(intent),"worker intent durably recorded before CreateProcess");
    OwnedCoreWorker worker;
    req(worker.launch(self(),{L"--root-tree",std::to_wstring(port)},port),"crash tree launch");
    req(await_owned(worker,p1::Root::exited),"crash same-job descendant actually held");
    DWORD code=99;req(worker.root_exit_code(code)&&code==0&&worker.retained(),"crash root exited normally");
    mark_file(marker(L"workercrash"));
    await_marker(fixture_path(L"p2-worker-go.effect"));
    ExitProcess(79); // OS closes held native job; no C++ retirement receipt
}
int root_tree(std::uint16_t port){
    Handle child=spawn({L"--listen",std::to_wstring(port)});
    return child.valid()?0:23;
}
int listener(std::uint16_t port){
    auto s=p1::exclusive_loopback_bind(port);
    if(!s.valid()||listen(s.get(),1)!=0)return 22;
    Sleep(30000);return 0;
}
void native_retire(){
    const auto port=fresh_port();provision(L"workerretire");
    {
        Journal j(db(L"workerretire"));req(j.claim(),"normal worker dirty");
        auto intent=p2::transition(j.state(),Kind::spawn_intent);intent.generation=intent.seq;
        req(j.record(intent),"normal worker intent");
        OwnedCoreWorker w;req(w.launch(self(),{L"--listen",std::to_wstring(port)},port)&&await_owned(w,p1::Root::running),"normal actual worker");
        const auto generation=j.state().generation;const DWORD pid=w.pid();const auto birth=w.root_birth();
        req(w.matches_root_receipt(pid,birth)&&j.prepare()&&j.next_op(Kind::consumed),"native synthetic scoped consumption");
        mark_file(marker(L"workerretire"));
        req(j.next_op(Kind::complete),"synthetic exact completion");
        req(!j.record(p2::transition(j.state(),Kind::clean)),"cannot clean with live generation");
        auto wrong=p2::transition(j.state(),Kind::retired);++wrong.generation;
        req(!j.record(wrong),"wrong generation refused");
        req(w.matches_root_receipt(pid,birth)&&j.state().generation==generation,"exact generation binding before R3 retire");
        req(w.retire(wait_ms)==p1::Decision::confirmed_empty&&exact_retirement(w)&&p1::endpoint_clear_probe(port),"exact tested R3 retirement");
        req(j.state().generation==generation&&j.record(p2::transition(j.state(),Kind::retired)),"persist matching generation retirement");
        req(j.record(p2::transition(j.state(),Kind::clean)),"clean only after R3 exact retirement receipt");
    }
    {
        Journal j(db(L"workerretire"));req(j.claim(),"clean native restart");
        req(!j.prepare(),"native retired request replay refused");
        req(j.clean_no_launch_fixture(),"no-launch restart clean");
    }
}
void run(){
    {Journal missing(db(L"missing"));req(!missing.valid()&&!exists(db(L"missing")),"missing file never created");}
    provision(L"corrupt");
    {Handle h(CreateFileW(db(L"corrupt").c_str(),GENERIC_WRITE,0,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_WRITE_THROUGH,nullptr));
     LARGE_INTEGER zero{};const char c='!';req(h.valid()&&file_plain(h.get())&&SetFilePointerEx(h.get(),zero,nullptr,FILE_END)&&write_exact(h.get(),&c,1),"fixture torn append");}
    {Journal bad(db(L"corrupt"));req(!bad.valid()&&!bad.claim(),"torn journal refused");}
    std::cout<<"PASS P2B1 missing and torn journal fail closed\n";
    for(std::size_t i=0;i<stages.size();++i){
        const auto& stage=stages[i];provision(stage);
        auto p=spawn({L"--crash",stage});wait_exit(p,79);
        Journal j(db(stage));req(j.valid(),"crash journal parse");
        req(j.state().dirty==(i!=5),"durable dirty state");
        req(exists(marker(stage))==(i>=3),"synthetic side effect count zero or one");
        if(i==0){req(j.state().ops.empty(),"no prepared request");}
        else {
            const Kind expected=i==1?Kind::prepared:(i<=3?Kind::consumed:Kind::complete);
            req(j.state().ops.size()==1&&j.state().ops[0].kind==expected,"exact durable request phase");
        }
        if(i!=5){req(!j.claim(),"dirty epoch blocks restart");}
        else{req(j.claim()&&!j.prepare()&&j.clean_no_launch_fixture(),"clean restart with replay refused");}
    }
    std::cout<<"PASS P2B2 six crash boundaries durable phases and no replay\n";
    const auto port=fresh_port();provision(L"workercrash");
    auto host=spawn({L"--worker-crash",std::to_wstring(port)});
    try{
        await_marker(marker(L"workercrash"));
        const auto t=p1::listeners(port);
        req(t.ok&&t.matching.size()==1&&t.matching[0].exact_ipv4,"parent observes actual descendant listener before host exit");
        auto probe=spawn({L"--probe",L"workercrash"});wait_exit(probe,0);
        mark_file(fixture_path(L"p2-worker-go.effect"));wait_exit(host,79);
    }catch(...){
        if(WaitForSingleObject(host.get(),0)==WAIT_TIMEOUT){TerminateProcess(host.get(),91);WaitForSingleObject(host.get(),1000);}
        throw;
    }
    {Journal j(db(L"workercrash"));req(j.valid()&&j.state().dirty&&j.state().generation!=0&&!j.claim(),"dirty worker epoch blocks after crash");}
    const ULONGLONG deadline=GetTickCount64()+wait_ms;bool cleared=false;
    do{if(p1::endpoint_clear_probe(port)){cleared=true;break;}Sleep(10);}while(GetTickCount64()<deadline);
    req(cleared,"owned descendant endpoint closed after host process death");
    {Journal j(db(L"workercrash"));req(j.valid()&&!j.claim(),"port clear never automatically reconciles unresolved epoch");}
    std::cout<<"PASS P2B3 real owned descendant before abrupt host exit; separate live host denied; dirty epoch blocks before and after endpoint clear\n";
    native_retire();
    std::cout<<"PASS P2B4 exact R3 generation retired before clean; clean restart refused replay\n";
    std::cout<<"WINDOWS_P2B_NATIVE_PASS benign_only=true model=false product=false power_loss=false native_acl=false authenticated_ipc=false\n";
}
}
int wmain(int argc,wchar_t**argv){
    p1::Winsock winsock;if(!winsock.ok())return 3;
    try{
        if(argc==3){
            const std::wstring role=argv[1],arg=argv[2];
            if(role==L"--crash"){
                if(!known_stage(arg)||arg==L"workercrash"||arg==L"workerretire")return 4;
                crash_boundary(arg);return 5;
            }
            if(role==L"--probe"){
                if(!known_stage(arg))return 4;
                Journal j(db(arg));return j.claim()?6:0;
            }
            const auto port=port_value(arg);if(port==0)return 4;
            if(role==L"--worker-crash"){worker_crash(port);return 5;}
            if(role==L"--root-tree")return root_tree(port);
            if(role==L"--listen")return listener(port);
            return 4;
        }
        if(argc!=1)return 4;
        run();return 0;
    }catch(const std::exception&e){std::cerr<<"P2B_FAIL "<<e.what()<<'\n';return 1;}
}
