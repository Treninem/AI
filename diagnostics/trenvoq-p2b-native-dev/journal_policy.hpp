#pragma once
#include <array>
#include <cstdint>
#include <vector>
#include <limits>
namespace p2 {
using U=std::uint64_t;
enum class Kind:U { header=1, open, spawn_intent, prepared, consumed, complete, cancelled, retired, clean };
struct Event {
    Kind kind=Kind::header;
    U seq=0,epoch=0,generation=0,principal=0,chat=0,root=0,ordinal=0,digest=0,ticket=0;
};
constexpr std::size_t width=88;
constexpr U magic=0x5032424a4e4c3031ull;
constexpr std::size_t max_records=128, capacity=8;
using Bytes=std::array<unsigned char,width>;
inline U checksum(const Bytes& b){
    U h=14695981039346656037ull;
    for(std::size_t i=0;i<width-8;++i){h^=b[i];h*=1099511628211ull;}
    return h;
}
inline void put(Bytes&b,std::size_t slot,U value){for(std::size_t i=0;i<8;++i)b[slot*8+i]=static_cast<unsigned char>(value>>(i*8));}
inline U get(const Bytes&b,std::size_t slot){U r=0;for(std::size_t i=0;i<8;++i)r|=static_cast<U>(b[slot*8+i])<<(i*8);return r;}
inline Bytes encode(const Event&e){
    Bytes b{};
    const std::array<U,10> values={static_cast<U>(e.kind),e.seq,e.epoch,e.generation,e.principal,e.chat,e.root,e.ordinal,e.digest,e.ticket};
    for(std::size_t i=0;i<values.size();++i)put(b,i,values[i]);
    put(b,10,checksum(b));return b;
}
inline bool decode(const Bytes&b,Event&e){
    if(get(b,10)!=checksum(b)||get(b,0)<static_cast<U>(Kind::header)||get(b,0)>static_cast<U>(Kind::clean))return false;
    e={static_cast<Kind>(get(b,0)),get(b,1),get(b,2),get(b,3),get(b,4),get(b,5),get(b,6),get(b,7),get(b,8),get(b,9)};
    return true;
}
inline bool identity(const Event&a,const Event&b){return a.principal==b.principal&&a.chat==b.chat&&a.root==b.root&&a.ordinal==b.ordinal;}
inline bool same_request(const Event&a,const Event&b){return identity(a,b)&&a.digest==b.digest&&a.ticket==b.ticket&&a.epoch==b.epoch&&a.generation==b.generation;}
inline bool empty_request(const Event&e){return e.principal==0&&e.chat==0&&e.root==0&&e.ordinal==0&&e.digest==0&&e.ticket==0;}
struct State {
    U seq=0,epoch=0,generation=0;
    bool initialized=false,dirty=false;
    std::vector<Event> ops;
    bool unresolved()const {for(const auto&e:ops)if(e.kind==Kind::prepared||e.kind==Kind::consumed)return true;return false;}
    bool can_open()const{return initialized&&!dirty&&generation==0&&!unresolved();}
    // Apply to a disposable candidate and commit only after durable append.
    bool apply(const Event&e){
        if(seq>=max_records||e.seq!=seq+1)return false;
        if(!initialized){
            if(e.kind!=Kind::header||e.epoch!=magic||e.generation!=0||!empty_request(e))return false;
            initialized=true;seq=e.seq;return true;
        }
        if(e.kind==Kind::open){
            if(!can_open()||e.epoch!=e.seq||e.generation!=0||!empty_request(e))return false;
            epoch=e.epoch;dirty=true;
        }else{
            if(!dirty||e.epoch!=epoch)return false;
            switch(e.kind){
            case Kind::spawn_intent:
                if(generation!=0||unresolved()||e.generation!=e.seq||!empty_request(e))return false;
                generation=e.generation;break;
            case Kind::prepared:
                if(e.generation!=generation||!e.principal||!e.chat||!e.root||e.ordinal>=128||!e.digest||e.ticket!=e.seq||
                   unresolved()||ops.size()>=capacity)return false;
                for(const auto&old:ops)if(identity(old,e))return false;
                ops.push_back(e);break;
            case Kind::consumed:case Kind::complete:case Kind::cancelled:{
                const Kind expected=e.kind==Kind::complete?Kind::consumed:Kind::prepared;
                bool found=false;
                for(auto&old:ops)if(same_request(old,e)&&old.kind==expected&&e.generation==generation){old.kind=e.kind;found=true;break;}
                if(!found)return false;
                break;}
            case Kind::retired:
                if(generation==0||generation!=e.generation||unresolved()||!empty_request(e))return false;
                generation=0;break;
            case Kind::clean:
                if(generation!=0||e.generation!=0||unresolved()||!empty_request(e))return false;
                dirty=false;break;
            default:return false;
            }
        }
        seq=e.seq;return true;
    }
};
inline Event transition(const State&s,Kind k){return {k,s.seq+1,s.epoch,s.generation,0,0,0,0,0,0};}
inline Event operation(const State&s,Kind k,U principal,U chat,U root,U ordinal,U digest,U ticket){
    return {k,s.seq+1,s.epoch,s.generation,principal,chat,root,ordinal,digest,ticket};
}
}
