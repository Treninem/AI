#if !defined(_WIN32)
#error Windows diagnostic source only
#endif
// Exact native P3e wrapper + exact inherited R2 asset/endpoint/retirement code.
// No Godot/native IPC or production permission claim.
#include "windows_app_bridge_source_only.cpp"
#include "captured_app_wires.hpp"
namespace {
const std::string fixture_principal="5043452d5245414c2d46495854555245"; // synthetic fixture only
using Requests=std::array<p3e::Request,4>;
Requests exact_wires(){
    Requests out;std::set<std::string> roots,chats,messages;
    for(std::size_t n=0;n<out.size();++n){
        const auto& pin=p3e_real_pins::pins[n];
        const std::string wire(reinterpret_cast<const char*>(pin.data),pin.size);
        req(p3e::build_request(wire,out[n])&&p3e::exact_request(out[n]),"app wire admission");
        const auto& r=out[n];
        req(p3e::full_sha256(r.wire)==pin.wire_sha256&&p3e::full_sha256(r.body)==pin.body_sha256&&r.body.size()==pin.body_size,"app exact wire body pins");
        req(r.max_tokens==128&&r.total_ms==120000&&r.stall_ms==90000&&r.response_bytes==4194304&&r.key==(n==1?"fixture_b":"fixture_a"),"app explicit finite limits");
        req(roots.insert(r.root).second&&chats.insert(r.chat).second&&messages.insert(r.message).second,"app synthetic identities distinct");
    }return out;
}
bool env_gate(){
    wchar_t b[4]{};const DWORD n=GetEnvironmentVariableW(L"P3E_APPROVED_REAL_FIXTURE",b,4);
    return n==1&&b[0]==L'1'&&b[1]==L'\0';
}
void host_resources(){
    MEMORYSTATUSEX host{};host.dwLength=static_cast<DWORD>(sizeof(host));
    req(GlobalMemoryStatusEx(&host)!=0&&host.ullTotalPhys>=8ull*1024u*1024u*1024u&&host.ullAvailPhys>=4ull*1024u*1024u*1024u,"app host resource gate");
}
void print_bind(std::size_t n,const p3e::Identity&i){
    std::cout<<"P3E_REAL_BIND role="<<p3e_real_pins::pins[n].role<<" wire_sha256="<<i.wire_sha256<<" body_sha256="<<i.body_sha256
      <<" epoch="<<i.epoch<<" generation="<<i.generation<<" ticket="<<i.ticket<<'\n';
}
void phase_failure(std::size_t n,const Journal&low,const p3e::WinJournal&full){
    const auto f=full.state().latest().empty()?0ull:static_cast<unsigned long long>(full.state().latest().back().phase);
    const auto l=low.state().ops.empty()?0ull:static_cast<unsigned long long>(low.state().ops.back().kind);
    std::cerr<<"P3E_LINK_PHASE role="<<p3e_real_pins::pins[n].role<<" full="<<f<<" low="<<l<<'\n';
}
void exact_identity(const p3e::Identity&i,const p3e::Request&r,std::size_t n){
    req(i.principal==fixture_principal&&p3e::request_identity(r,i)&&i.wire_sha256==p3e_real_pins::pins[n].wire_sha256&&
        i.body_sha256==p3e_real_pins::pins[n].body_sha256&&i.ordinal==0&&i.ticket==i.generation+1,"app full identity bound");
}
std::vector<std::wstring> command(const Pins& pins,const p3e::Request&r,std::uint16_t port,const FixtureKey& key){
    const auto& model=r.key=="fixture_b"?model_b:model_a;
    const std::wstring alias(r.alias.begin(),r.alias.end());
    // Byte-for-byte same fixed engine flags as qualified R2; selected key
    // controls only exact model leaf and exact alias, no arbitrary arguments.
    return {L"-m",pins.model_dir+L"\\"+model.name,L"--host",L"127.0.0.1",L"--port",std::to_wstring(port),
        L"--ctx-size",L"4096",L"--parallel",L"1",L"--threads",L"2",L"--threads-batch",L"2",L"--batch-size",L"32",L"--ubatch-size",L"16",
        L"--gpu-layers",L"0",L"--cache-ram",L"0",L"--alias",alias,L"--jinja",L"--reasoning",L"off",L"--no-webui",L"--no-ui-mcp-proxy",L"--no-cache-prompt",L"--slots",L"--api-key-file",key.path,L"--log-disable"};
}
void exact_cleanup(OwnedCoreWorker&w,std::uint16_t port){
    req(w.retire(wait_ms)==p1::Decision::confirmed_empty&&exact_retirement(w)&&p1::endpoint_clear_probe(port),"app exact owned cleanup");
}
void generation(const Pins&pins,std::uint16_t port,const p3e::Request&r,std::size_t n,Journal&low,p3e::WinJournal&full){
    host_resources();req(p3e::clean_pair(full.state(),low.state())&&p1::endpoint_clear_probe(port),"app prelaunch clear pair");
    p3e::Identity i;req(p3e::begin_app_generation(low,full,r,fixture_principal,i),"app full bind before launch");
    exact_identity(i,r,n);print_bind(n,i);
    FixtureKey key(static_cast<unsigned>(n));
    OwnedCoreWorker w;Sample samples;bool retirement_attempted=false;
    try{
        const auto startup=GetTickCount64();
        req(w.launch(pins.engine_dir+L"\\llama-server.exe",command(pins,r,port,key),port),"app exact engine launch");
        req(health_ready(w,port,samples),"app exact same root health");
        const auto ready=GetTickCount64();
        p3c::Http unauth;req(verified_get(w,port,ReadOp::slots,"",unauth,samples)&&unauth.status()==401,"app unauthenticated slots denied");
        p3c::Http pre;req(verified_get(w,port,ReadOp::slots,key.key,pre,samples)&&slot_idle(pre),"app authenticated one idle slot");
        const std::function<bool()> never_cancel=[](){return false;};
        p3e::PendingResponse pending;
        if(n==3){
            // Exact tested wrapper calls cancel once after dual consume and
            // peer reverify BEFORE send, then once at receive-loop entry AFTER
            // successful send. Cancel at the latter boundary. We observe no
            // response receipt, not whether model computed any tokens.
            unsigned consumed_checks=0;
            const std::function<bool()> cancel_after_send=[&](){
                if(p3e::binding_matches(full.state(),low.state(),i,p3e::Phase::consumed,p2::Kind::consumed))return ++consumed_checks>=2;
                return false;
            };
            const bool accepted=p3e::actual_once_app(w,low,full,port,r,i,key.key,samples,cancel_after_send,pending);
            req(!accepted&&consumed_checks==2&&p3e::binding_matches(full.state(),low.state(),i,p3e::Phase::consumed,p2::Kind::consumed),"app cancellation after send boundary");
            std::string forbidden;
            req(!p3e::retire_and_commit_app(w,low,full,port,r,pending,never_cancel,forbidden)&&forbidden.empty(),"app cancelled receipt denied");
            const auto retirement=GetTickCount64();retirement_attempted=true;exact_cleanup(w,port);
            req(!p3e::clean_pair(full.state(),low.state())&&!full.state().clean()&&low.state().unresolved(),"app cancellation remains dirty");
            std::cout<<"P3E_REAL_CANCEL after_send=true receipt=false exact_owned_retire=true dirty=true cleanup_ms="<<(GetTickCount64()-retirement)<<'\n';
            return;
        }
        const auto request_begin=GetTickCount64();
        if(!p3e::actual_once_app(w,low,full,port,r,i,key.key,samples,never_cancel,pending)){
            phase_failure(n,low,full);throw std::runtime_error("app actual bridge request failed");
        }
        const auto complete=GetTickCount64();
        std::string receipt;retirement_attempted=true;
        req(p3e::retire_and_commit_app(w,low,full,port,r,pending,never_cancel,receipt),"app actual retire dual clean receipt");
        const auto retired=GetTickCount64();
        req(p3e::clean_pair(full.state(),low.state())&&exact_retirement(w)&&p1::endpoint_clear_probe(port),"app exact retirement after receipt");
        // Re-parse actual returned SSE (no synthesized text, no content log).
        p3e::Sse verified(r.alias,r.response_bytes,r.max_tokens,p3e::context_tokens);
        req(!receipt.empty()&&verified.feed(receipt)&&verified.finish_http()&&!verified.content().empty(),"app returned raw SSE reverified");
        const auto receipt_hash=p3e::full_sha256(receipt);
        req(p3e::hexlen(receipt_hash,64)&&verified.completion_tokens()>0&&verified.completion_tokens()<=r.max_tokens&&
            samples.root_samples>0&&samples.root_ws>0&&samples.root_private>0&&samples.minimum_available!=std::numeric_limits<std::uint64_t>::max(),"app complete receipt metrics");
        std::cout<<"P3E_REAL_RECEIPT role="<<p3e_real_pins::pins[n].role<<" sse_sha256="<<receipt_hash
          <<" startup_ms="<<(ready-startup)<<" bridge_ms="<<(complete-request_begin)<<" retire_commit_ms="<<(retired-complete)
          <<" prompt_tokens="<<verified.prompt_tokens()<<" completion_tokens="<<verified.completion_tokens()<<" visible_bytes="<<verified.content().size()
          <<" root_ws="<<samples.root_ws<<" root_private="<<samples.root_private<<" samples="<<samples.root_samples<<" minimum_host_available="<<samples.minimum_available<<'\n';
    }catch(...){
        if(w.retained()){
            if(retirement_attempted)std::cerr<<"P3E_LINK_CLEANUP_UNCERTAIN\n";
            else{
                try{exact_cleanup(w,port);}
                catch(...){std::cerr<<"P3E_LINK_CLEANUP_UNCERTAIN\n";}
            }
        }
        throw;
    }
}
p3e::Request distinct_request(const p3e::Request&r){
    p3c::Json j;req(p3c::parse_json(r.wire,j),"app fresh synthetic control");
    j.object.at("root_id").text=std::string(32,'f');
    j.object.at("chat_id").text="fresh-control-chat";j.object.at("message_id").text="fresh-control-message";
    p3e::Request out;req(p3e::build_request(p3e::serialize(j),out),"app fresh control admitted");return out;
}
void real_link(const Requests&requests){
    host_resources();
    Pins pins;
    const auto exe=self();const auto split=exe.find_last_of(L'\\');
    req(split!=std::wstring::npos,"app scratch root");
    auto scratch=pin_dir(exe.substr(0,split));
    req(scratch.valid(),"app scratch root pinned");
    const auto port=fresh_port();
    const auto low_path=fixture_path(L"p3e-real-low.bin"),full_path=fixture_path(L"p3e-real-full.bin");
    {
        Journal low(low_path,true);p3e::WindowsFullStorage storage(full_path,true);p3e::WinJournal full(storage,fixture_principal,true);
        req(low.valid()&&full.valid()&&p3e::clean_pair(full.state(),low.state()),"app fresh pair provisioned");
    }
    {
        Journal low(low_path);p3e::WindowsFullStorage storage(full_path);p3e::WinJournal full(storage,fixture_principal);
        req(low.valid()&&full.valid(),"app reopen initial pair");
        for(std::size_t n=0;n<3;++n)generation(pins,port,requests[n],n,low,full);
    }
    {
        Journal low(low_path);p3e::WindowsFullStorage storage(full_path);p3e::WinJournal full(storage,fixture_principal);
        req(low.valid()&&full.valid()&&p3e::clean_pair(full.state(),low.state())&&full.state().latest().size()==3,"app exact clean restart");
        const auto lo_seq=low.state().seq,fu_seq=full.state().seq();
        for(std::size_t n=0;n<3;++n){
            exact_identity(full.state().latest()[n].id,requests[n],n);
            p3e::Identity denied;req(!p3e::begin_app_generation(low,full,requests[n],fixture_principal,denied),"app completed replay denied");
        }
        p3c::Json edited;req(p3c::parse_json(requests[0].wire,edited),"app exact changed body control");
        edited.object.at("root_id").text=std::string(32,'e');
        edited.object.at("payload").object.at("messages").array[1].object.at("content").text+=" Changed synthetic request.";
        p3e::Request changed;req(p3e::build_request(p3e::serialize(edited),changed),"app changed body admitted structurally");
        p3e::Identity denied;req(!p3e::begin_app_generation(low,full,changed,fixture_principal,denied)&&low.state().seq==lo_seq&&full.state().seq()==fu_seq&&p1::endpoint_clear_probe(port),"app same saved message changed root body denied");
        std::cout<<"P3E_REAL_REOPEN completed=3 full_identity=true replay_denied=3 changed_root_body_denied=true no_launch=true\n";
        generation(pins,port,requests[3],3,low,full);
    }
    {
        Journal low(low_path);p3e::WindowsFullStorage storage(full_path);p3e::WinJournal full(storage,fixture_principal);
        req(low.valid()&&full.valid()&&full.state().latest().size()==4&&!p3e::clean_pair(full.state(),low.state()),"app dirty restart retained");
        const auto& i=full.state().latest().back().id;exact_identity(i,requests[3],3);
        req(p3e::binding_matches(full.state(),low.state(),i,p3e::Phase::consumed,p2::Kind::consumed),"app exact consumed restart");
        const auto fresh=distinct_request(requests[3]);const auto lo_seq=low.state().seq,fu_seq=full.state().seq();
        p3e::Identity denied;
        req(!p3e::begin_app_generation(low,full,fresh,fixture_principal,denied)&&
            !p3e::begin_app_generation(low,full,requests[3],fixture_principal,denied)&&low.state().seq==lo_seq&&full.state().seq()==fu_seq&&
            p1::endpoint_clear_probe(port),"app dirty restart no fifth");
        std::cout<<"P3E_REAL_DIRTY_REOPEN full_identity=true consumed=true fresh_denied=true replay_denied=true no_fifth=true endpoint_clear=true\n";
    }
    std::cout<<"P3E_REAL_LINK_WINDOWS_PASS actual_model=true app_wire=true owned=true product=false ipc_auth=false quality=false whole_4g=false\n";
}
}
int wmain(int argc,wchar_t**argv){
    try{
        if(argc!=2||std::wstring(argv[1])!=L"--approved-p3e-real-fixture"){
            std::cout<<"P3E_REAL_LINK_DISABLED no_flag=true model=false\n";return 0;
        }
        const auto requests=exact_wires();
        if(!p3c_assets::enabled){
            std::cout<<"P3E_REAL_LINK_DISABLED default_off=true model=false wire_pins=4\n";return 0;
        }
        if(!env_gate())return 2;
        p1::Winsock winsock;if(!winsock.ok())return 3;
        real_link(requests);return 0;
    }catch(const std::exception&e){std::cerr<<"P3E_LINK_FAIL "<<e.what()<<'\n';return 1;}
}
