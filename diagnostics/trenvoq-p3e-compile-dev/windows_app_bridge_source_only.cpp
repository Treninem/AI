// Source-only diagnostic adapter. No executable entry point or automatic
// model selection. Native compilation and actual app-owned private pipe not yet qualified.
#if !defined(_WIN32)
#error Windows diagnostic source only
#endif
#include "r2_reference_include.hpp" // only final entry renamed; no main
#include "reconcile.hpp"
#include "full_journal_windows.hpp"
#include <functional>
namespace p3e {
using WinJournal=FullJournal<WindowsFullStorage>;
inline std::string full_sha256(const std::string& data){
    Sha256 sha;
    std::vector<unsigned char> bytes(data.begin(),data.end());
    if(data.empty()||data.size()>std::numeric_limits<DWORD>::max()||!sha.init()||
       !sha.add(bytes.data(),static_cast<DWORD>(data.size())))return {};
    return sha.finish();
}
inline bool exact_request(const Request& r){
    Request v;
    return build_request(r.wire,v)&&v.root==r.root&&v.chat==r.chat&&v.message==r.message&&v.key==r.key&&v.body==r.body&&v.alias==r.alias&&
        v.max_tokens==r.max_tokens&&v.stall_ms==r.stall_ms&&v.total_ms==r.total_ms&&v.response_bytes==r.response_bytes;
}
inline bool request_identity(const Request&r,const Identity&i){
    return exact_request(r)&&valid_identity(i)&&r.root==i.root&&r.chat==i.chat&&r.message==i.message&&r.key==i.key&&
        full_sha256(r.wire)==i.wire_sha256&&full_sha256(r.body)==i.body_sha256;
}
// Native composition root supplies trusted principal from owned bootstrap,
// held private pipe and exact pinned asset custody; no caller-controlled path.
inline bool begin_app_generation(Journal& low,WinJournal& full,const Request&r,const std::string& principal,Identity& out){
    if(!low.valid()||!full.valid()||!clean_pair(full.state(),low.state())||!exact_request(r))return false;
    const auto seq=low.state().seq;
    Identity i{principal,r.root,r.chat,r.message,r.key,full_sha256(r.wire),full_sha256(r.body),0,seq+1,seq+2,seq+3};
    FullState simulation=full.state();
    if(!valid_identity(i)||!simulation.apply({Phase::bind,simulation.seq()+1,i}))return false;
    // Both ledgers must be coherent after every crash before another worker;
    // any partial transaction leaves dirty or mismatched state. No recovery.
    if(!low.claim()||low.state().epoch!=i.epoch||!full.record(Phase::bind,i))return false;
    auto spawn=p2::transition(low.state(),p2::Kind::spawn_intent);spawn.generation=spawn.seq;
    if(spawn.generation!=i.generation||!low.record(spawn))return false;
    out=std::move(i);return true; // only now caller may launch exact selected asset
}
class PendingResponse final {
    Identity id;DWORD pid=0;FILETIME birth{};std::string sse;
    // Private custody: caller cannot fabricate or edit a validated result.
    friend bool actual_once_app(OwnedCoreWorker&,Journal&,WinJournal&,std::uint16_t,const Request&,const Identity&,
        const std::string&,Sample&,const std::function<bool()>&,PendingResponse&);
    friend bool retire_and_commit_app(OwnedCoreWorker&,Journal&,WinJournal&,std::uint16_t,const Request&,
        PendingResponse&,const std::function<bool()>&,std::string&);
public:
    PendingResponse()=default;
    PendingResponse(const PendingResponse&)=delete;
    PendingResponse& operator=(const PendingResponse&)=delete;
    PendingResponse(PendingResponse&&)=default;
    PendingResponse& operator=(PendingResponse&&)=default;
};
inline bool actual_once_app(OwnedCoreWorker&w,Journal&low,WinJournal&full,std::uint16_t port,const Request&r,const Identity&i,
    const std::string&key,Sample&samples,const std::function<bool()>&cancel,PendingResponse& out){
    out={};const DWORD pid=w.pid();const auto birth=w.root_birth();
    if(!cancel||cancel()||!request_identity(r,i)||!w.matches_root_receipt(pid,birth)||low.state().seq+1!=i.ticket||
       low.state().epoch!=i.epoch||low.state().generation!=i.generation||full.state().latest().empty()||
       full.state().latest().back().phase!=Phase::bind||!same_identity(full.state().latest().back().id,i))return false;
    const auto post=fixed_post(r.body,key);
    if(post.empty()||post.size()>16384u||!low.record(low_prepare(low.state(),i)))return false;
    auto sock=p3::connect_loopback_fixture(port);
    if(!sock.valid()||cancel()||!p3::verified_peer(sock.get(),w,port,pid,birth)||
       !binding_matches(full.state(),low.state(),i,Phase::bind,p2::Kind::prepared))return false;
    if(!full.record(Phase::consumed,i)||!low.next_op(p2::Kind::consumed)||
       !binding_matches(full.state(),low.state(),i,Phase::consumed,p2::Kind::consumed)||
       !p3::verified_peer(sock.get(),w,port,pid,birth)||cancel())return false;
    const auto begin=GetTickCount64();
    if(!send_bounded(sock.get(),post))return false;
    Response response(r);ULONGLONG progress=begin;char b[8192]{};
    while(GetTickCount64()-begin<r.total_ms&&GetTickCount64()-progress<r.stall_ms&&!response.framing_done()){
        if(cancel())return false;
        samples.poll(w);int n=0;if(!recv_poll(sock.get(),b,static_cast<int>(sizeof(b)),n))return false;
        if(cancel())return false;
        if(n==-2)continue;
        if(n==0)return false; // exact framing never completed; EOF is terminal
        const auto old=response.visible_so_far();
        if(!response.feed(std::string_view(b,static_cast<std::size_t>(n))))return false;
        if(response.visible_so_far()>old)progress=GetTickCount64();
    }
    if(cancel()||!response.framing_done()||GetTickCount64()-begin>=r.total_ms||GetTickCount64()-progress>=r.stall_ms||
       !exact_close(sock.get())||cancel()||GetTickCount64()-begin>=r.total_ms||GetTickCount64()-progress>=r.stall_ms||
       !response.finish_exact_eof()||!response.validated_sse()||!w.matches_root_receipt(pid,birth))return false;
    sock.reset();
    if(!low.next_op(p2::Kind::complete)||!full.record(Phase::complete,i)||
       !binding_matches(full.state(),low.state(),i,Phase::complete,p2::Kind::complete)||cancel())return false;
    out.id=i;out.pid=pid;out.birth=birth;out.sse=*response.validated_sse();return true; // actual exact validated SSE, not synthesized content
}
// Exact R3 ownership receipt before publication. Cancels/error never reopen
// dirty state. Caller must retire owned worker even on failure as cleanup,
// without falsely marking clean if operation uncertain.
inline bool retire_and_commit_app(OwnedCoreWorker&w,Journal&low,WinJournal&full,std::uint16_t port,const Request&r,
    PendingResponse& pending,const std::function<bool()>&cancel,std::string& receipt_sse){
    receipt_sse.clear();
    const auto i=pending.id;
    if(!cancel||!request_identity(r,i)||pending.sse.empty()||!w.matches_root_receipt(pending.pid,pending.birth)||
       !binding_matches(full.state(),low.state(),i,Phase::complete,p2::Kind::complete))return false;
    if(w.retire(wait_ms)!=p1::Decision::confirmed_empty||!exact_retirement(w)||!p1::endpoint_clear_probe(port))return false;
    if(!low.record(p2::transition(low.state(),p2::Kind::retired))||!full.record(Phase::retired,i))return false;
    if(!low.record(p2::transition(low.state(),p2::Kind::clean))||!full.record(Phase::clean,i)||!clean_pair(full.state(),low.state()))return false;
    if(cancel())return false; // completed receipt never replays even if lost/cancelled before app publication
    receipt_sse=std::move(pending.sse);pending={};return true;
}
} // namespace p3e
