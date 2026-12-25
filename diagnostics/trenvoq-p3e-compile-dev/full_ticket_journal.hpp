#pragma once
#include "app_bridge.hpp"
#include <array>
#include <vector>
#include <cstdint>
#include <cstring>
namespace p3e {
using U=std::uint64_t;
struct Identity {
    // All identity fields retained exactly, no truncation. Native principal
    // must come from trusted boot scope, NOT app request.
    std::string principal,root,chat,message,key,wire_sha256,body_sha256;
    U ordinal=0,epoch=0,generation=0,ticket=0;
};
inline bool hexlen(std::string_view s,std::size_t n){
    return s.size()==n&&std::all_of(s.begin(),s.end(),[](char c){return(c>='0'&&c<='9')||(c>='a'&&c<='f');});
}
inline bool valid_identity(const Identity& i){
    return hexlen(i.principal,32)&&hexlen(i.root,32)&&!i.chat.empty()&&i.chat.size()<=128&&i.chat.find('\0')==std::string::npos&&p3c::utf8_valid(i.chat)&&
        !i.message.empty()&&i.message.size()<=128&&i.message.find('\0')==std::string::npos&&p3c::utf8_valid(i.message)&&
        (i.key=="fixture_a"||i.key=="fixture_b")&&hexlen(i.wire_sha256,64)&&hexlen(i.body_sha256,64)&&!i.ordinal&&i.epoch&&i.generation&&i.ticket;
}
inline bool same_identity(const Identity&a,const Identity&b){
    return a.principal==b.principal&&a.root==b.root&&a.chat==b.chat&&a.message==b.message&&a.key==b.key&&a.wire_sha256==b.wire_sha256&&a.body_sha256==b.body_sha256&&
        a.ordinal==b.ordinal&&a.epoch==b.epoch&&a.generation==b.generation&&a.ticket==b.ticket;
}
inline bool same_scope(const Identity&a,const Identity&b){
    return a.principal==b.principal&&((a.root==b.root)||(a.chat==b.chat&&a.message==b.message&&a.ordinal==b.ordinal));
}
enum class Phase:U {bind=1,consumed,complete,retired,clean};
struct FullEvent {Phase phase=Phase::bind;U seq=0;Identity id;};
// Same diagnostic capacity as P2b; exactly five durable records per operation.
// No unbounded append, silent rotation, or product lifetime claim.
constexpr std::size_t capacity=8, full_records=capacity*5;
constexpr std::size_t field_width=32+32+128+128+16+64+64;
constexpr std::size_t full_width=8*8+field_width+7*2+8; // fixed lengths + exact bytes + corruption check
using FullBytes=std::array<unsigned char,full_width>;
inline void put64(FullBytes& b,std::size_t at,U n){for(std::size_t j=0;j<8;j++)b[at+j]=static_cast<unsigned char>(n>>(j*8));}
inline U get64(const FullBytes& b,std::size_t at){U n=0;for(std::size_t j=0;j<8;j++)n|=static_cast<U>(b[at+j])<<(j*8);return n;}
inline U checksum(const FullBytes& b){U v=14695981039346656037ull;for(std::size_t i=0;i<b.size()-8;i++){v^=b[i];v*=1099511628211ull;}return v;}
inline bool put_field(FullBytes& b,std::size_t& at,const std::string&s,std::size_t cap){
    if(s.size()>cap)return false;
    b[at]=static_cast<unsigned char>(s.size());b[at+1]=static_cast<unsigned char>(s.size()>>8);at+=2;
    std::memcpy(b.data()+at,s.data(),s.size());at+=cap;return true;
}
inline bool get_field(const FullBytes& b,std::size_t& at,std::string& s,std::size_t cap){
    const std::size_t n=static_cast<std::size_t>(b[at])|(static_cast<std::size_t>(b[at+1])<<8);at+=2;
    if(n>cap||!std::all_of(b.begin()+static_cast<std::ptrdiff_t>(at+n),b.begin()+static_cast<std::ptrdiff_t>(at+cap),[](unsigned char v){return v==0;}))return false;
    s.assign(reinterpret_cast<const char*>(b.data()+at),n);at+=cap;return true;
}
inline bool encode(const FullEvent&e,FullBytes& b){
    if(!valid_identity(e.id)||!e.seq||e.seq>full_records||static_cast<U>(e.phase)<1||static_cast<U>(e.phase)>5)return false;
    b={};put64(b,0,0x50334546554c4c31ull);put64(b,8,static_cast<U>(e.phase));put64(b,16,e.seq);
    put64(b,24,e.id.ordinal);put64(b,32,e.id.epoch);put64(b,40,e.id.generation);put64(b,48,e.id.ticket); // reserved slot 56 zero
    std::size_t at=64;
    if(!put_field(b,at,e.id.principal,32)||!put_field(b,at,e.id.root,32)||!put_field(b,at,e.id.chat,128)||!put_field(b,at,e.id.message,128)||
        !put_field(b,at,e.id.key,16)||!put_field(b,at,e.id.wire_sha256,64)||!put_field(b,at,e.id.body_sha256,64)||at!=b.size()-8)return false;
    put64(b,at,checksum(b));return true;
}
inline bool decode(const FullBytes&b,FullEvent&e){
    if(get64(b,0)!=0x50334546554c4c31ull||get64(b,b.size()-8)!=checksum(b)||get64(b,56)||get64(b,8)<1||get64(b,8)>5)return false;
    e={};e.phase=static_cast<Phase>(get64(b,8));e.seq=get64(b,16);e.id.ordinal=get64(b,24);e.id.epoch=get64(b,32);e.id.generation=get64(b,40);e.id.ticket=get64(b,48);
    std::size_t at=64;
    return get_field(b,at,e.id.principal,32)&&get_field(b,at,e.id.root,32)&&get_field(b,at,e.id.chat,128)&&get_field(b,at,e.id.message,128)&&
        get_field(b,at,e.id.key,16)&&get_field(b,at,e.id.wire_sha256,64)&&get_field(b,at,e.id.body_sha256,64)&&at==b.size()-8&&e.seq&&e.seq<=full_records&&valid_identity(e.id);
}
class FullState final {
    U seq_=0;
    std::vector<FullEvent> latest_;
public:
    U seq()const{return seq_;}
    bool clean()const{return latest_.empty()||latest_.back().phase==Phase::clean;}
    const std::vector<FullEvent>& latest()const{return latest_;}
    bool apply(const FullEvent&e){
        if(!valid_identity(e.id)||e.seq!=seq_+1||e.seq>full_records||static_cast<U>(e.phase)<1||static_cast<U>(e.phase)>5)return false;
        if(e.phase==Phase::bind){
            if(!clean()||latest_.size()>=capacity)return false;
            for(const auto& old:latest_){
                if(old.id.principal!=e.id.principal||same_scope(old.id,e.id)||old.id.ticket>=e.id.ticket||old.id.generation>=e.id.generation||old.id.epoch>e.id.epoch)return false;
            }
            latest_.push_back(e);
        }else{
            if(latest_.empty()||!same_identity(latest_.back().id,e.id)||static_cast<U>(e.phase)!=static_cast<U>(latest_.back().phase)+1)return false;
            latest_.back()=e;
        }
        seq_=e.seq;return true;
    }
};
// Storage backend must use exclusive owned file and durable exact append. On
// unknown append never retry, reopen and reconcile against low-level P2 journal.
inline bool header(std::string_view principal,FullBytes& b){
    if(!hexlen(principal,32))return false;
    b={};put64(b,0,0x5033454844523031ull);
    std::copy(principal.begin(),principal.end(),b.begin()+8);put64(b,b.size()-8,checksum(b));return true;
}
template<class Storage> class FullJournal final {
    Storage& storage_;FullState state_{};bool healthy_=false;std::string principal_;
public:
    // create=true is allowed only after explicit O_EXCL/CREATE_NEW
    // provisioning, not a recovery fallback. Existing empty/lost header blocks.
    explicit FullJournal(Storage& s,std::string principal,bool create=false):storage_(s),principal_(std::move(principal)){
        std::vector<FullBytes> rows;FullBytes h{};
        if(!header(principal_,h)||!storage_.read(rows)||rows.size()>full_records+1)return;
        if(create){if(!rows.empty()||!storage_.append_flush(h))return;}
        else{
            if(rows.empty()||rows.front()!=h)return;
            for(std::size_t n=1;n<rows.size();n++){FullEvent e;if(!decode(rows[n],e)||e.id.principal!=principal_||!state_.apply(e))return;}
        }
        healthy_=true;
    }
    bool valid()const{return healthy_;}
    const FullState& state()const{return state_;}
    bool record(Phase phase,const Identity&i){
        if(!healthy_||i.principal!=principal_)return false;
        FullEvent e{phase,state_.seq()+1,i};FullState next=state_;FullBytes bytes{};
        if(!next.apply(e)||!encode(e,bytes))return false;
        if(!storage_.append_flush(bytes)){healthy_=false;return false;}
        state_=std::move(next);return true;
    }
};
} // namespace p3e
