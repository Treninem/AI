#if !defined(_WIN32)
#error Native Windows fixture only
#endif
#include "owned_core_worker_windows_p1.h"
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
using p1::Decision;using p1::Root;using p1::Job;using p1::Endpoint;
using trenvoq_core_worker::OwnedCoreWorker;using trenvoq_core_worker::Handle;
namespace {
constexpr DWORD wait_ms=5000;
void req(bool ok,const char* why){if(!ok)throw std::runtime_error(why);}
void mark(const char* x){std::cout<<x<<'\n';}
std::wstring self(){wchar_t path[32768]{};const DWORD n=GetModuleFileNameW(nullptr,path,32768);req(n!=0&&n<32768,"fixture image path");return std::wstring(path,n);}
std::uint16_t parse_port(const std::wstring&s){
    if(s.empty()||s.size()>5)return 0;unsigned value=0;
    for(wchar_t c:s){if(c<L'0'||c>L'9')return 0;value=value*10u+static_cast<unsigned>(c-L'0');}
    return value>0&&value<=65535u?static_cast<std::uint16_t>(value):0;
}
std::uint16_t fresh_port(){auto s=p1::exclusive_loopback_bind(0);req(s.valid(),"ephemeral exclusive bind");const auto p=p1::bound_port(s);req(p!=0,"ephemeral port");s.reset();req(p1::endpoint_clear_probe(p),"fresh port clear");return p;}
std::vector<std::wstring> args(const wchar_t* role,std::uint16_t p){return {role,std::to_wstring(p)};}
// Harmless helper only. A trusted root already in OUR private job creates its
// descendant normally: no breakaway, no arbitrary command and no inherited
// handles. The root exits without closing the child's listener.
int root_tree(std::uint16_t port){
    const auto exe=self();std::wstring command;
    if(!trenvoq_core_worker::commandline(exe,args(L"--listen",port),command))return 20;
    STARTUPINFOW start{};start.cb=static_cast<DWORD>(sizeof(start));PROCESS_INFORMATION pi{};
    if(!CreateProcessW(exe.c_str(),command.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,nullptr,&start,&pi))return 21;
    Handle process(pi.hProcess),thread(pi.hThread);
    // Parent process exits now; descendant uses bounded life and a private
    // exact IPv4 loopback listener without accepting connections.
    return 0;
}
int idle_listener(std::uint16_t port){auto s=p1::exclusive_loopback_bind(port);if(!s.valid()||listen(s.get(),1)!=0)return 22;Sleep(30000);return 0;}
bool await_state(OwnedCoreWorker& w,Root root,Job job,Endpoint endpoint){
    const ULONGLONG deadline=GetTickCount64()+wait_ms;
    do {const auto e=w.inspect();if(e.root==root&&e.job==job&&e.endpoint==endpoint)return true;Sleep(10);}while(GetTickCount64()<deadline);
    return false;
}
bool clear_receipt(const OwnedCoreWorker& w){const auto e=w.last_retired_receipt();return e.root==Root::exited&&e.job==Job::empty&&e.endpoint==Endpoint::clear&&e.exclusive_bind&&!w.retained();}
void trace_evidence(const char* label,const p1::Evidence&e){
    std::cerr<<' '<<label<<"_root="<<static_cast<int>(e.root)<<" "<<label<<"_job="<<static_cast<int>(e.job)<<" "<<label<<"_endpoint="<<static_cast<int>(e.endpoint)<<" "<<label<<"_bind="<<e.exclusive_bind;
}
void retire(OwnedCoreWorker&w,std::uint16_t port){
    const auto begin=GetTickCount64();const auto decision=w.retire(wait_ms);
    if(decision!=Decision::confirmed_empty){
        const auto t=w.retirement_trace();const auto& ep=t.endpoint;
        std::cerr<<"P1_RETIRE_TRACE stage="<<t.stage<<" decision="<<static_cast<int>(decision)<<" elapsed_ms="<<(GetTickCount64()-begin)
                 <<" retained="<<w.retained()<<" called="<<t.terminate_called<<" success="<<t.terminate_success<<" terminate_error="<<t.terminate_error
                 <<" root_matches="<<t.root_matches<<" wait="<<t.raw_wait<<" wait_error="<<t.wait_error<<" active="<<t.active<<" job_error="<<t.job_error
                 <<" observations="<<t.observations<<" owned_drains="<<t.owned_drains<<" bind_error="<<t.bind_error;
        trace_evidence("before",t.before);trace_evidence("last",t.last);
        std::cerr<<" table_ok="<<ep.table_ok<<" matches="<<ep.matching<<" listener_pid="<<ep.pid<<" exact_ipv4="<<ep.exact_ipv4
                 <<" open_error="<<ep.open_error<<" alive="<<ep.alive<<" info="<<ep.info<<" member="<<ep.member<<" second_ok="<<ep.second_ok<<" stable="<<ep.stable<<'\n';
    }
    req(decision==Decision::confirmed_empty,"retirement receipt");req(clear_receipt(w),"exact root exit + private job zero + endpoint clear/bind");req(p1::endpoint_clear_probe(port),"port clear after receipt");}
int restart_refused(std::uint16_t port){
    // New native process, synthetic unresolved incumbent epoch supplied by
    // test; no durable production recovery state is claimed. Must not start.
    OwnedCoreWorker restarted(p1::PriorEpoch::unresolved);
    return restarted.quarantined()&&!restarted.launch(self(),args(L"--listen",port),port)&&restarted.starts()==0?0:23;
}
void run(){
    const auto exe=self();
    const auto port=fresh_port();OwnedCoreWorker worker;
    req(worker.launch(exe,args(L"--root-tree",port),port),"start exact owned root tree");
    req(await_state(worker,Root::exited,Job::active,Endpoint::owned),"root exited but own descendant listener alive");
    DWORD exit=99;req(worker.root_exit_code(exit)&&exit==0,"root exited normally before descendant");
    req(worker.retained()&&worker.starts()==1,"retain exact job after root exit");
    mark("PASS P1A root exited while private job active and own descendant listener held");
    const auto birth=worker.root_birth();FILETIME bad_birth=birth;bad_birth.dwLowDateTime^=1u;
    req(worker.matches_root_receipt(worker.pid(),birth)&&!worker.matches_root_receipt(worker.pid()^1u,birth)&&!worker.matches_root_receipt(worker.pid(),bad_birth),"stale PID/birth receipt denied");
    const ULONGLONG time0=GetTickCount64();
    req(worker.await_drained(25)==Decision::pending,"bounded observation timeout, descendant still active");
    req(GetTickCount64()-time0<2000u&&worker.retained()&&worker.starts()==1,"pending no release");
    req(!worker.launch(exe,args(L"--listen",port),port)&&worker.starts()==1,"no new start before job empty");
    req(await_state(worker,Root::exited,Job::active,Endpoint::owned),"descendant survives observation timeout");
    mark("PASS P1B stale receipt denied, timeout pending, second launch refused while descendant alive");
    retire(worker,port);
    mark("PASS P1C exact private job terminated, root exited, ActiveProcesses=0 and endpoint clear/bind before receipt");
    std::cout<<"P1_R3_NATIVE_OWNED_DRAIN_POLLS="<<worker.retirement_trace().owned_drains<<'\n';
    req(worker.launch(exe,args(L"--listen",port),port)&&worker.starts()==2,"next activation only after receipt");
    req(await_state(worker,Root::running,Job::active,Endpoint::owned),"new exact worker listener owned");
    retire(worker,port);
    mark("PASS P1D same port second activation after confirmed retirement; new worker retired");
    const auto peer_port=fresh_port();
    OwnedCoreWorker old,peer;
    req(old.launch(exe,args(L"--exit",peer_port),peer_port),"old root no listener");
    req(await_state(old,Root::exited,Job::empty,Endpoint::clear),"old job empty before foreign rebind");
    req(!old.launch(exe,args(L"--listen",peer_port),peer_port)&&old.starts()==1&&old.retained(),"explicit retirement receipt still required even after passive empty observation");
    req(peer.launch(exe,args(L"--listen",peer_port),peer_port),"independent foreign peer exact private job");
    req(await_state(peer,Root::running,Job::active,Endpoint::owned),"foreign peer has listener");
    req(old.inspect().endpoint==Endpoint::foreign,"old exact job cannot own new foreign listener");
    req(old.await_drained(0)==Decision::quarantined&&old.quarantined()&&old.retained(),"foreign rebind blocks retirement receipt");
    req(!old.launch(exe,args(L"--listen",peer_port),peer_port)&&old.starts()==1&&old.retire(wait_ms)==Decision::quarantined,"quarantine sticky and no retry");
    OwnedCoreWorker blocked;
    req(!blocked.launch(exe,args(L"--listen",peer_port),peer_port)&&blocked.quarantined()&&blocked.starts()==0,"initial foreign endpoint refused before create");
    req(peer.live_identity()&&peer.inspect().endpoint==Endpoint::owned,"foreign peer untouched");
    mark("PASS P1E foreign endpoint rebind and prelaunch collision quarantine; unrelated peer survives");
    retire(peer,peer_port);
    req(old.quarantined()&&!old.launch(exe,args(L"--listen",peer_port),peer_port),"quarantine not auto-cleared after foreign exit");
    const auto restart_port=fresh_port();OwnedCoreWorker restart_process;
    req(restart_process.launch(exe,args(L"--restart-check",restart_port),restart_port),"new process restart guard fixture");
    req(await_state(restart_process,Root::exited,Job::empty,Endpoint::clear),"new process exits after unresolved epoch refusal");
    exit=99;req(restart_process.root_exit_code(exit)&&exit==0,"new process unresolved epoch refused before create");
    retire(restart_process,restart_port);
    mark("PASS P1F independent restart process refuses synthetic unresolved prior epoch, no new start");
    const auto cleanup_port=fresh_port();
    {
        OwnedCoreWorker cleanup;
        req(cleanup.launch(exe,args(L"--root-tree",cleanup_port),cleanup_port),"cleanup root tree start");
        req(await_state(cleanup,Root::exited,Job::active,Endpoint::owned),"cleanup descendant held");
        // Destructor is only failure cleanup, not safe retirement receipt.
        // Never start another worker here on its released port.
    }
    const ULONGLONG deadline=GetTickCount64()+wait_ms;bool cleared=false;
    do{if(p1::endpoint_clear_probe(cleanup_port)){cleared=true;break;}Sleep(10);}while(GetTickCount64()<deadline);
    req(cleared,"exact private job cleanup closes descendant listener");
    mark("PASS P1G destructor cleanup observation: descendant listener gone, no second activation");
    mark("WINDOWS_P1_WORKER_RETIREMENT_PASS benign_children=true native_job=true loopback_only=true no_model=true no_product=true durable_restart=false same_socket_transport=false");
}
}
int wmain(int argc,wchar_t**argv){
    p1::Winsock winsock;if(!winsock.ok()){std::cerr<<"WSA initialization failed\n";return 3;}
    if(argc==3){
        const std::wstring role=argv[1];const auto port=parse_port(argv[2]);if(port==0)return 4;
        if(role==L"--root-tree")return root_tree(port);
        if(role==L"--listen")return idle_listener(port);
        if(role==L"--exit")return 0;
        if(role==L"--restart-check")return restart_refused(port);
        return 5;
    }
    if(argc!=1)return 6;
    try{run();return 0;}catch(const std::exception&e){std::cerr<<"P1_FAIL "<<e.what()<<'\n';return 1;}
}
