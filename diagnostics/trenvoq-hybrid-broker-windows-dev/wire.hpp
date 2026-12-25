#pragma once
#include "broker.hpp"
#include <array>
#include <type_traits>
#include <algorithm>
namespace win_fixture {
using dev::U;
constexpr std::uint32_t version=1,magic=0x54524232u;
enum class Verb:std::uint32_t { begin=1,idle,recovery,advance,dispatch,poll,cancel,exit };
struct Request {U seq=0,value=0;std::uint32_t v=0,verb=0,key=0,reserved=0;};
struct Reply {U seq=0,ticket=0;std::uint32_t v=0,retry=0,fallback=0,reserved=0;std::array<char,40> status{};};
struct Shared {std::uint32_t marker=0,child_pid=0;Request control{},request{};Reply response{},observed{};};
static_assert(std::is_trivially_copyable<Request>::value&&std::is_standard_layout<Request>::value,"fixed request");
static_assert(std::is_trivially_copyable<Reply>::value&&std::is_standard_layout<Reply>::value,"fixed reply");
static_assert(std::is_trivially_copyable<Shared>::value&&std::is_standard_layout<Shared>::value,"shared wire layout");
static_assert(sizeof(Request)==32&&sizeof(Reply)==72&&sizeof(Shared)==216,"exact x64 wire layout");
inline bool same(const Request&a,const Request&b){return a.seq==b.seq&&a.value==b.value&&a.v==b.v&&a.verb==b.verb&&a.key==b.key&&a.reserved==b.reserved;}
inline bool same(const Reply&a,const Reply&b){return a.seq==b.seq&&a.ticket==b.ticket&&a.v==b.v&&a.retry==b.retry&&a.fallback==b.fallback&&a.reserved==b.reserved&&a.status==b.status;}
inline dev::Key parse_key(std::uint32_t k){switch(k){case 1:return dev::Key::general;case 2:return dev::Key::coder;case 3:return dev::Key::opus_ru_en;case 4:return dev::Key::opus_en_ru;default:return dev::Key::none;}}
inline Reply form_reply(U seq,const dev::Result&r){Reply o{};o.seq=seq;o.v=version;o.ticket=r.ticket;o.retry=r.retry?1u:0u;o.fallback=r.fallback?1u:0u;const std::string text=r.status.size()<o.status.size()?r.status:"malformed_result";std::copy(text.begin(),text.end(),o.status.begin());return o;}
inline dev::Result execute(dev::Broker&b,U peer,const Request&q,U now){
 if(q.v!=version||q.seq==0||q.value==0||q.reserved!=0||(q.verb!=static_cast<std::uint32_t>(Verb::begin)&&q.key!=0))return {"malformed",0,false,false};
 switch(static_cast<Verb>(q.verb)){
 case Verb::begin:return b.begin(peer,q.value,dev::Op::generate,parse_key(q.key),now);
 case Verb::idle:return b.begin(peer,q.value,dev::Op::idle,dev::Key::none,now);
 case Verb::recovery:return b.begin(peer,q.value,dev::Op::recovery,dev::Key::none,now);
 case Verb::advance:return b.advance(peer,q.value,now);
 case Verb::dispatch:return b.dispatch(peer,q.value,now);
 case Verb::poll:return b.poll(peer,q.value,now);
 case Verb::cancel:return b.cancel(peer,q.value,now);
 default:return {"malformed",0,false,false};
 }
}
}
