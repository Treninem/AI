#if !defined(_WIN32)
#error Windows diagnostic fixture only
#endif
#define wmain p2b_original_fixture_entry
#include "windows_epoch_fixture.cpp" // exact tested P2b journal + R3 helper implementation
#undef wmain
#include "connected_peer_windows.hpp" // exact tested P3b same-socket gate
#include "json_sse.hpp"
#include <bcrypt.h>
#include <psapi.h>
#include <set>
#include <array>
#include <iomanip>
#if defined(TRENVOQ_P3C_REAL_ASSETS)
#include "real_asset_manifest.hpp" // generated ONLY from verified official archive in approved scratch
#else
#include "asset_manifest.hpp" // default disabled, compile-only
#endif
namespace {
bool trace_fail(const char* stage){std::cerr<<"P3C_TRACE "<<stage<<'\n';return false;}
constexpr p3c_assets::AssetSpec model_a{L"qwen3.gguf",1282439264ull,"d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"};
constexpr p3c_assets::AssetSpec model_b{L"hy-mt2.gguf",1133080448ull,"dc5f44fcf1fa496ee7ad725982c0c8c553a4de00259b53af84c4b89fb0c06699"};
std::string hex(const unsigned char* bytes,std::size_t n){
    constexpr char digits[]="0123456789abcdef";std::string out;out.reserve(n*2u);
    for(std::size_t i=0;i<n;++i){out.push_back(digits[bytes[i]>>4]);out.push_back(digits[bytes[i]&15u]);}return out;
}
struct Sha256 {
    BCRYPT_ALG_HANDLE alg=nullptr;BCRYPT_HASH_HANDLE hash=nullptr;std::vector<unsigned char> obj;
    ~Sha256(){if(hash)BCryptDestroyHash(hash);if(alg)BCryptCloseAlgorithmProvider(alg,0);}
    bool init(){
        DWORD bytes=0,got=0;
        if(BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)<0||
           BCryptGetProperty(alg,BCRYPT_OBJECT_LENGTH,reinterpret_cast<PUCHAR>(&bytes),static_cast<ULONG>(sizeof(bytes)),&got,0)<0||got!=sizeof(bytes)||bytes==0||bytes>1048576u)return false;
        obj.resize(bytes);
        return BCryptCreateHash(alg,&hash,obj.data(),static_cast<ULONG>(obj.size()),nullptr,0,0)>=0;
    }
    bool add(unsigned char* b,DWORD n){return BCryptHashData(hash,b,n,0)>=0;}
    std::string finish(){std::array<unsigned char,32> out{};return BCryptFinishHash(hash,out.data(),static_cast<ULONG>(out.size()),0)>=0?hex(out.data(),out.size()):"";}
};
Handle pin_asset(const std::wstring&path,const p3c_assets::AssetSpec&spec){
    auto h=trenvoq_core_worker::pin_image(path);req(h.valid()&&file_plain(h.get()),"asset plain pinned handle");
    LARGE_INTEGER size{};req(GetFileSizeEx(h.get(),&size)&&size.QuadPart>=0&&static_cast<std::uint64_t>(size.QuadPart)==spec.size,"asset exact size");
    Sha256 sha;req(sha.init(),"CNG SHA256 init");
    std::array<unsigned char,65536> bytes{};std::uint64_t consumed=0;
    for(;;){
        DWORD n=0;req(ReadFile(h.get(),bytes.data(),static_cast<DWORD>(bytes.size()),&n,nullptr)!=0,"asset read");
        if(!n)break;
        consumed+=n;req(consumed<=spec.size&&sha.add(bytes.data(),n),"asset hash bytes");
    }
    req(consumed==spec.size&&sha.finish()==spec.sha256,"asset exact SHA256");
    LARGE_INTEGER zero{};req(SetFilePointerEx(h.get(),zero,nullptr,FILE_BEGIN)!=0,"asset rewind");
    return h; // hold immutable read-only-share file handle throughout generation
}
Handle pin_dir(const std::wstring&path){
    Handle h(CreateFileW(path.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,
                        FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr));
    BY_HANDLE_FILE_INFORMATION b{};
    req(h.valid()&&GetFileInformationByHandle(h.get(),&b)!=0&&(b.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0&&
        (b.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)==0,"plain retained directory");
    return h; // deny delete/rename while held (fixture-only trusted ancestry)
}
bool safe_leaf(const std::wstring&n){
    if(n.empty()||n==L"."||n==L".."||n.size()>128||n.back()==L'.')return false;
    for(const wchar_t c:n)if(!((c>=L'a'&&c<=L'z')||(c>=L'A'&&c<=L'Z')||(c>=L'0'&&c<=L'9')||c==L'.'||c==L'_'||c==L'-'))return false;
    return true;
}
void exact_directory(const std::wstring&path,const std::set<std::wstring>&expected){
    WIN32_FIND_DATAW data{};HANDLE search=FindFirstFileW((path+L"\\*").c_str(),&data);req(search!=INVALID_HANDLE_VALUE,"enumerate exact asset directory");
    std::set<std::wstring> found;bool valid=true;
    do{
        const std::wstring n=data.cFileName;
        if(n==L"."||n==L"..")continue;
        if(!safe_leaf(n)||(data.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))!=0||!found.insert(n).second){valid=false;break;}
    }while(FindNextFileW(search,&data)!=0);
    const DWORD last=GetLastError();FindClose(search);
    req(valid&&last==ERROR_NO_MORE_FILES&&found==expected,"exact flat asset directory inventory");
}
struct Pins {
    std::wstring engine_dir=fixture_path(L"p3real-assets\\engine");
    std::wstring model_dir=fixture_path(L"p3real-assets\\models");
    std::vector<Handle> retained;
    Pins(){
        req(p3c_assets::enabled&&!p3c_assets::engine.empty()&&p3c_assets::engine.size()<=128,"real asset manifest not enabled");
        retained.emplace_back(pin_dir(fixture_path(L"p3real-assets")));
        retained.emplace_back(pin_dir(engine_dir));retained.emplace_back(pin_dir(model_dir));
        std::set<std::wstring> engine_set;
        for(const auto&spec:p3c_assets::engine){
            req(safe_leaf(spec.name)&&engine_set.insert(spec.name).second,"pinned engine inventory identity");
            retained.emplace_back(pin_asset(engine_dir+L"\\"+spec.name,spec));
        }
        req(engine_set.count(L"llama-server.exe")==1,"exact engine leaf present");
        exact_directory(engine_dir,engine_set);
        retained.emplace_back(pin_asset(model_dir+L"\\"+model_a.name,model_a));
        retained.emplace_back(pin_asset(model_dir+L"\\"+model_b.name,model_b));
        exact_directory(model_dir,{model_a.name,model_b.name});
    }
};
struct FixtureKey {
    std::string key;std::wstring path;Handle held;
    explicit FixtureKey(unsigned ordinal){
        std::array<unsigned char,32> bytes{};req(BCryptGenRandom(nullptr,bytes.data(),static_cast<ULONG>(bytes.size()),BCRYPT_USE_SYSTEM_PREFERRED_RNG)>=0,"ephemeral fixture key");
        key=hex(bytes.data(),bytes.size());path=fixture_path(L"p3real-key-"+std::to_wstring(ordinal)+L".txt");
        {
            Handle f(CreateFileW(path.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_WRITE_THROUGH,nullptr));
            const auto body=key+"\n";
            req(f.valid()&&file_plain(f.get())&&write_exact(f.get(),body.data(),static_cast<DWORD>(body.size())),"ephemeral key file");
        }
        held=trenvoq_core_worker::pin_image(path);req(held.valid(),"hold ephemeral key file");
        std::array<char,65> check{};LARGE_INTEGER size{};
        req(GetFileSizeEx(held.get(),&size)&&size.QuadPart==static_cast<LONGLONG>(check.size())&&
            read_exact(held.get(),check.data(),static_cast<DWORD>(check.size()))&&std::string(check.data(),check.size())==key+"\n","exact ephemeral key file");
        // Dedicated runner scratch ACL, NOT production security. Never log key,
        // argv or raw HTTP headers. File not included in evidence artifacts.
    }
};
struct Sample {
    std::uint64_t root_ws=0,root_private=0,root_samples=0,minimum_available=std::numeric_limits<std::uint64_t>::max();
    ULONGLONG next=0;
    void poll(const OwnedCoreWorker&w){
        const auto now=GetTickCount64();if(now<next)return;next=now+100u;
        MEMORYSTATUSEX memory{};memory.dwLength=static_cast<DWORD>(sizeof(memory));
        if(GlobalMemoryStatusEx(&memory)!=0)minimum_available=std::min(minimum_available,static_cast<std::uint64_t>(memory.ullAvailPhys));
        // Query/read-only exact retained root measurement; no PID kill or
        // adoption. This is root sampled memory, NOT whole private job.
        if(!w.live_identity())return;
        const DWORD pid=w.pid();const auto birth=w.root_birth();
        Handle h(OpenProcess(PROCESS_QUERY_INFORMATION|PROCESS_VM_READ,FALSE,pid));FILETIME actual{};
        if(!h.valid()||GetProcessId(h.get())!=pid||!trenvoq_core_worker::get_birth(h.get(),actual)||CompareFileTime(&birth,&actual)!=0)return;
        PROCESS_MEMORY_COUNTERS_EX c{};c.cb=static_cast<DWORD>(sizeof(c));
        if(GetProcessMemoryInfo(h.get(),reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&c),static_cast<DWORD>(sizeof(c)))&&w.live_identity()&&w.matches_root_receipt(pid,birth)){
            root_ws=std::max(root_ws,static_cast<std::uint64_t>(c.WorkingSetSize));
            root_private=std::max(root_private,static_cast<std::uint64_t>(c.PrivateUsage));++root_samples;
        }
    }
};
bool send_bounded(SOCKET sock,const std::string&data){
    if(data.empty()||data.size()>16384u)return false;
    std::size_t offset=0;const auto deadline=GetTickCount64()+3000u;
    while(offset<data.size()&&GetTickCount64()<deadline){
        const int n=send(sock,data.data()+offset,static_cast<int>(data.size()-offset),0);
        if(n<=0)return false;
        offset+=static_cast<std::size_t>(n);
    }
    return offset==data.size();
}
bool recv_poll(SOCKET sock,char* buffer,int cap,int& n){
    fd_set readers;FD_ZERO(&readers);FD_SET(sock,&readers);timeval tv{};tv.tv_usec=100000;
    const int ready=select(0,&readers,nullptr,nullptr,&tv);
    if(ready<0)return false;
    if(ready==0){n=-2;return true;}
    n=recv(sock,buffer,cap,0);return n>=0;
}
std::string make_get(const char* path,const std::string&key){
    std::string reqline="GET ";reqline+=path;reqline+=" HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\nAccept: application/json\r\n";
    if(!key.empty())reqline+="Authorization: Bearer "+key+"\r\n";
    return reqline+"\r\n";
}
bool exact_close(SOCKET sock){
    const auto deadline=GetTickCount64()+2000u;char b[1]{};
    while(GetTickCount64()<deadline){
        int n=0;if(!recv_poll(sock,b,1,n))return false;
        if(n==-2)continue;
        return n==0;
    }
    return false;
}
enum class ReadOp {health,slots};
bool verified_get(OwnedCoreWorker&w,std::uint16_t port,ReadOp op,const std::string&key,p3c::Http&out,Sample&samples){
    auto sock=p3::connect_loopback_fixture(port);
    if(!sock.valid()||!p3::verified_peer(sock.get(),w,port,w.pid(),w.root_birth()))return trace_fail("get_connect_or_peer");
    if(!send_bounded(sock.get(),make_get(op==ReadOp::health?"/health":"/slots",key)))return trace_fail("get_send");
    const auto deadline=GetTickCount64()+2000u;char b[8192]{};
    while(GetTickCount64()<deadline&&!out.done()){
        samples.poll(w);int n=0;if(!recv_poll(sock.get(),b,static_cast<int>(sizeof(b)),n))return trace_fail("get_receive");
        if(n==-2)continue;
        if(n==0){if(!out.eof())return trace_fail("get_http_truncated");return true;}
        if(!out.feed(std::string_view(b,static_cast<std::size_t>(n))))return trace_fail("get_http_framing");
    }
    if(!out.done()||!out.eof()||!exact_close(sock.get()))return trace_fail("get_eof");
    return true;
}
bool health_ready(OwnedCoreWorker&w,std::uint16_t port,Sample&samples){
    const auto deadline=GetTickCount64()+120000u;
    do{
        samples.poll(w);const auto e=w.inspect();
        if(e.root!=p1::Root::running||e.job!=p1::Job::active||e.endpoint==p1::Endpoint::foreign||e.endpoint==p1::Endpoint::unknown)return trace_fail("health_root_or_listener");
        if(e.endpoint==p1::Endpoint::owned){
            p3c::Http reply;
            if(!verified_get(w,port,ReadOp::health,"",reply,samples))return false;
            if(reply.status()==200&&reply.content_is("application/json")){
                p3c::Json obj;const bool ok=p3c::parse_json(reply.body(),obj);
                if(!(ok&&obj.get("status")&&obj.get("status")->str("ok")))return trace_fail("health_json");
                return true;
            }
            if(reply.status()!=503)return trace_fail("health_status");
        }
        Sleep(100);
    }while(GetTickCount64()<deadline);
    return trace_fail("health_deadline");
}
bool slot_idle(const p3c::Http&reply){
    if(reply.status()!=200||!reply.content_is("application/json"))return false;
    p3c::Json obj;if(!p3c::parse_json(reply.body(),obj)||obj.kind!=p3c::JKind::array||obj.array.size()!=1)return false;
    const auto* processing=obj.array[0].get("is_processing");
    return processing&&processing->kind==p3c::JKind::boolean&&processing->text=="false";
}
std::string fixed_body(const std::string&alias){
    // Identical user-only harmless translation prompt for all three technical
    // generations; not general Chat, not a quality score or user data.
    return "{\"model\":\""+alias+"\",\"messages\":[{\"role\":\"user\",\"content\":\"Translate into Russian. Output only the translation: The train arrives at noon.\"}],\"temperature\":0.0,\"top_p\":1.0,\"top_k\":0,\"min_p\":0.0,\"repeat_penalty\":1.05,\"seed\":20261225,\"max_tokens\":64,\"stream\":true,\"stream_options\":{\"include_usage\":true},\"cache_prompt\":false,\"chat_template_kwargs\":{\"enable_thinking\":false}}";
}
p2::U body_digest64(const std::string&body){
    // Diagnostic P2b fixed-width digest, first 64 bits of SHA256 of exact
    // serialized body. Full cryptographic scoped digest is a product gate.
    std::vector<unsigned char> data;data.reserve(body.size());for(char c:body)data.push_back(static_cast<unsigned char>(c));Sha256 sha;
    req(sha.init()&&sha.add(data.data(),static_cast<DWORD>(data.size())),"body digest");
    const auto digest=sha.finish();p2::U v=0;
    req(digest.size()==64,"body digest result");
    for(std::size_t i=0;i<16;++i){
        const char c=digest[i];const unsigned n=c>='0'&&c<='9'?static_cast<unsigned>(c-'0'):static_cast<unsigned>(c-'a'+10);v=(v<<4)|n;
    }
    req(v!=0,"body digest nonzero");return v;
}
std::string fixed_post(const std::string&body,const std::string&key){
    return "POST /v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\nAccept: text/event-stream\r\nContent-Type: application/json\r\nAuthorization: Bearer "+key+"\r\nContent-Length: "+std::to_string(body.size())+"\r\n\r\n"+body;
}
struct Timing {ULONGLONG ttft=0,total=0;std::size_t prompt=0,completion=0,visible=0;};
bool actual_once(OwnedCoreWorker&w,Journal&j,std::uint16_t port,const std::string&alias,const std::string&key,p2::U root,Sample&samples,Timing&timing){
    const DWORD pid=w.pid();const auto birth=w.root_birth();
    const auto generation=j.state().generation,epoch=j.state().epoch;
    const auto body=fixed_body(alias);
    const auto prepared=p2::operation(j.state(),Kind::prepared,7,8,root,0,body_digest64(body),j.state().seq+1);
    if(!j.record(prepared))return trace_fail("prepare_journal");
    auto sock=p3::connect_loopback_fixture(port);
    if(!sock.valid())return trace_fail("chat_connect");
    if(!p3::verified_peer(sock.get(),w,port,pid,birth))return trace_fail("preconsume_peer");
    // Exact one durable consume, then same exact retained tuple reverified.
    if(!j.next_op(Kind::consumed))return trace_fail("consume_journal");
    if(j.state().generation!=generation||j.state().epoch!=epoch||
       j.state().ops.empty()||!p2::same_request(j.state().ops.back(),prepared)||j.state().ops.back().kind!=Kind::consumed)return trace_fail("postconsume_identity");
    if(!p3::verified_peer(sock.get(),w,port,pid,birth))return trace_fail("postconsume_peer");
    const auto begin=GetTickCount64();
    if(!send_bounded(sock.get(),fixed_post(body,key)))return trace_fail("chat_send"); // no retry, state remains dirty consumed
    p3c::Http http;p3c::Sse sse(alias);std::size_t consumed=0;bool saw=false;char b[8192]{};
    auto progress=begin;
    while(GetTickCount64()-begin<120000u&&GetTickCount64()-progress<90000u&&!http.done()){
        samples.poll(w);
        int n=0;if(!recv_poll(sock.get(),b,static_cast<int>(sizeof(b)),n))return trace_fail("chat_receive");
        if(n==-2)continue;
        if(n==0){if(!http.eof())return trace_fail("chat_http_truncated");break;}
        if(!http.feed(std::string_view(b,static_cast<std::size_t>(n))))return trace_fail("chat_http_framing");
        if(http.headers_ready()){
            if(http.status()!=200)return trace_fail("chat_status");
            if(!http.content_is("text/event-stream"))return trace_fail("chat_content_type");
            const auto old=sse.content().size();
            if(!sse.feed(std::string_view(http.body()).substr(consumed))){
                const std::string_view why=sse.error();
                if(why=="identity"||why=="id_changed")return trace_fail("chat_sse_identity");
                if(why=="usage"||why=="usage_values")return trace_fail("chat_sse_usage");
                if(why=="finish_not_stop"||why=="incomplete_finish")return trace_fail("chat_sse_finish");
                return trace_fail("chat_sse_protocol");
            }
            consumed=http.body().size();
            if(sse.content().size()>old){
                progress=GetTickCount64();
                if(!saw){timing.ttft=progress-begin;saw=true;}
            }
        }
    }
    if(!http.done()||!http.eof())return trace_fail("chat_http_incomplete");
    if(!sse.finish_http())return trace_fail("chat_sse_incomplete");
    if(!saw)return trace_fail("chat_visible_empty");
    if(!exact_close(sock.get()))return trace_fail("chat_eof");
    timing.total=GetTickCount64()-begin;timing.prompt=sse.prompt_tokens();timing.completion=sse.completion_tokens();timing.visible=sse.content().size();
    sock.reset(); // exact response received; no content/secret to artifact
    if(!j.next_op(Kind::complete))return trace_fail("complete_journal");
    return true;
}
void real_run(){
    MEMORYSTATUSEX host{};host.dwLength=static_cast<DWORD>(sizeof(host));
    req(GlobalMemoryStatusEx(&host)!=0&&host.ullTotalPhys>=8ull*1024u*1024u*1024u&&host.ullAvailPhys>=4ull*1024u*1024u*1024u,"diagnostic host resource gate");
    Pins pins; // fails closed before journal/worker if default disabled
    const auto port=fresh_port();const auto path=fixture_path(L"p3real-epoch.bin");
    {Journal create(path,true);req(create.valid()&&create.state().can_open(),"fresh authorized diagnostic journal");}
    {
    Journal j(path);req(j.claim(),"durable real diagnostic epoch");
    const std::array<const p3c_assets::AssetSpec*,3> models={&model_a,&model_b,&model_a};
    for(unsigned i=0;i<models.size();++i){
        host.dwLength=static_cast<DWORD>(sizeof(host));
        req(GlobalMemoryStatusEx(&host)!=0&&host.ullAvailPhys>=4ull*1024u*1024u*1024u,"available before next model");
        const auto begin=GetTickCount64();
        const auto model=models[i];const std::string alias=i==1?"TRENVOQ_DIAG_B":"TRENVOQ_DIAG_A";
        const std::wstring wide_alias(alias.begin(),alias.end());
        FixtureKey key(i);
        auto intent=p2::transition(j.state(),Kind::spawn_intent);intent.generation=intent.seq;
        req(j.record(intent),"durable model generation intent");
        const auto generation=j.state().generation;
        OwnedCoreWorker w;
        const std::vector<std::wstring> args={L"-m",pins.model_dir+L"\\"+model->name,L"--host",L"127.0.0.1",L"--port",std::to_wstring(port),
            L"--ctx-size",L"4096",L"--parallel",L"1",L"--threads",L"2",L"--threads-batch",L"2",L"--batch-size",L"32",L"--ubatch-size",L"16",
            L"--gpu-layers",L"0",L"--cache-ram",L"0",L"--alias",wide_alias,L"--jinja",L"--reasoning",L"off",L"--no-webui",L"--no-ui-mcp-proxy",L"--no-cache-prompt",L"--slots",L"--api-key-file",key.path,L"--log-disable"};
        req(w.launch(pins.engine_dir+L"\\llama-server.exe",args,port),"exact real engine launch");
        const DWORD held_pid=w.pid();const auto held_birth=w.root_birth();
        Sample samples;req(health_ready(w,port,samples),"verified same-root health deadline");
        const auto ready=GetTickCount64();
        p3c::Http unauth;req(verified_get(w,port,ReadOp::slots,"",unauth,samples)&&unauth.status()==401,"unauthenticated slots denied");
        p3c::Http pre;req(verified_get(w,port,ReadOp::slots,key.key,pre,samples)&&slot_idle(pre),"authenticated one idle slot");
        Timing timing;req(actual_once(w,j,port,alias,key.key,100u+i,samples,timing),"actual bounded same-socket chat");
        const auto retired_begin=GetTickCount64();
        // Full HTTP/SSE technical receipt + actual R3 retirement before next
        // model. No claim slot idle/reusable after completion; always retire.
        req(j.state().generation==generation&&w.matches_root_receipt(held_pid,held_birth),"same generation before retirement");
        const bool retired=w.retire(wait_ms)==p1::Decision::confirmed_empty&&exact_retirement(w)&&p1::endpoint_clear_probe(port);
        if(!retired)trace_fail("retire");
        req(retired,"exact real R3 retirement");
        req(j.record(p2::transition(j.state(),Kind::retired)),"durable real generation retired");
        req(samples.root_samples>0&&samples.minimum_available!=std::numeric_limits<std::uint64_t>::max(),"root memory evidence");
        std::cout<<"P3C_REAL_GENERATION role="<<(i==0?"A1":i==1?"B":"A2")<<" startup_ms="<<(ready-begin)
                 <<" ttft_ms="<<timing.ttft<<" response_ms="<<timing.total<<" retire_ms="<<(GetTickCount64()-retired_begin)
                 <<" prompt_tokens="<<timing.prompt<<" completion_tokens="<<timing.completion<<" visible_bytes="<<timing.visible
                 <<" sampled_root_ws_bytes="<<samples.root_ws<<" sampled_root_private_bytes="<<samples.root_private
                 <<" samples="<<samples.root_samples<<" minimum_host_available_bytes="<<samples.minimum_available<<'\n';
    }
    req(j.record(p2::transition(j.state(),Kind::clean)),"durable clean after three real retirements");
    }
    {
        Journal reopened(path);req(reopened.claim(),"clean diagnostic restart");
        const auto digest=body_digest64(fixed_body("TRENVOQ_DIAG_A"));
        req(!reopened.record(p2::operation(reopened.state(),Kind::prepared,7,8,100,0,digest,reopened.state().seq+1)),"actual completed operation cannot replay after restart");
        req(reopened.clean_no_launch_fixture(),"no new worker after restart probe");
    }
    std::cout<<"P3C_REAL_WINDOWS_PASS sequential=true replay_denied=true product=false quality=false whole_4g=false\n";
}
}
int p3c_r2_exact_reference_entry(int argc,wchar_t**argv){
    try{
        if(argc!=2||std::wstring(argv[1])!=L"--approved-real-fixture"||!p3c_assets::enabled){
            std::cout<<"P3C_REAL_DISABLED default_off=true model=false\n";return 0;
        }
        p1::Winsock winsock;if(!winsock.ok())return 3;
        real_run();return 0;
    }catch(const std::exception&e){std::cerr<<"P3C_FAIL "<<e.what()<<'\n';return 1;}
}
