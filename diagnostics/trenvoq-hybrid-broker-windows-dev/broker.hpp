#pragma once
#include <cstdint>
#include <set>
#include <string>
#include <utility>
#include <limits>
namespace dev {
using U=std::uint64_t;
enum class Key { none, general, coder, opus_ru_en, opus_en_ru };
enum class State { empty,resident,starting,retiring,unknown };
enum class Op { generate,idle,recovery };
enum class Phase { free,acquired,retiring,starting,ready,dispatched,quarantined };
enum class Outcome { accepted,pending,done,failed };
struct Snapshot {State state=State::unknown; unsigned owned=0; bool foreign=true,verified=false,idle=false,ready=false,confirmed_empty=false; U identity=0,retired=0;Key key=Key::none;};
struct Receipt { Outcome outcome=Outcome::failed; U identity=0; };
struct Result { std::string status; U ticket=0; bool retry=false, fallback=false; };
struct Native {
 virtual ~Native()=default;
 virtual Snapshot observe()=0;
 virtual Receipt retire(U)=0;
 virtual Receipt start(Key)=0;
 virtual Receipt dispatch(U,U)=0;
 virtual Receipt completion(U)=0;
 virtual Receipt cancel(U)=0;
};
inline bool key_ok(Key k){return k==Key::general||k==Key::coder||k==Key::opus_ru_en||k==Key::opus_en_ru;}
inline bool empty(const Snapshot&s){return s.state==State::empty&&s.owned==0&&!s.foreign&&s.verified&&s.idle&&!s.ready&&s.confirmed_empty&&s.identity==0&&s.key==Key::none;}
inline bool same(const Snapshot&a,const Snapshot&b){return a.state==b.state&&a.owned==b.owned&&a.foreign==b.foreign&&a.verified==b.verified&&a.idle==b.idle&&a.ready==b.ready&&a.confirmed_empty==b.confirmed_empty&&a.identity==b.identity&&a.retired==b.retired&&a.key==b.key;}
inline bool resident(const Snapshot&s){return s.state==State::resident&&s.owned==1&&!s.foreign&&s.verified&&s.idle&&s.ready&&!s.confirmed_empty&&s.identity!=0&&key_ok(s.key);}
inline bool busy_resident(const Snapshot&s,U id,Key k){return s.state==State::resident&&s.owned==1&&!s.foreign&&s.verified&&!s.idle&&s.ready&&!s.confirmed_empty&&s.identity==id&&s.key==k;}
inline bool transitional(const Snapshot&s,State st,U id,Key k){return s.state==st&&s.owned==1&&!s.foreign&&s.verified&&!s.idle&&!s.ready&&!s.confirmed_empty&&s.identity==id&&s.key==k;}
class Broker {
 Native& n; const bool enabled; const std::size_t capacity; const U ttl;
 U serial=0,peer=0,ticket=0,request=0,deadline=0,identity=0; Key target=Key::none,prior=Key::none; Op op=Op::generate; Phase phase=Phase::free;
 std::set<U> ledger; Snapshot initial;
 Snapshot observe() noexcept {try{return n.observe();}catch(...){return {};}}
 Receipt retire(U id) noexcept {try{return n.retire(id);}catch(...){return {};}}
 Receipt start(Key k) noexcept {try{return n.start(k);}catch(...){return {};}}
 Receipt send_generation(U id,U req) noexcept {try{return n.dispatch(id,req);}catch(...){return {};}}
 Receipt completion(U id) noexcept {try{return n.completion(id);}catch(...){return {};}}
 Receipt stop_generation(U id) noexcept {try{return n.cancel(id);}catch(...){return {};}}
 Result r(const char* x)const{return {x,ticket,false,false};}
 Result refuse(const char*x)const{return {x,0,false,false};}
 Result fault(){phase=Phase::quarantined;return r("quarantined");}
 Result release(const char* x){Result out=r(x);phase=Phase::free;peer=ticket=request=deadline=identity=0;target=prior=Key::none;return out;}
 bool authorized(U who,U t)const{return phase!=Phase::free&&who==peer&&t!=0&&t==ticket;}
 bool matches(const Snapshot&s)const{return resident(s)&&s.identity==identity&&s.key==target;}
 Result start_from_empty(U expected_retired){
  // Called under the same held lease, independent observation immediately before start.
  auto s=observe(); if(!empty(s)||s.retired!=expected_retired)return fault();
  const U previous=expected_retired;
  const auto a=start(target);
  if((a.outcome!=Outcome::accepted&&a.outcome!=Outcome::pending&&a.outcome!=Outcome::done)||a.identity==0||a.identity==previous)return fault();
  identity=a.identity;phase=Phase::starting;return r("starting");
 }
 Result completed_retire(const Snapshot&s){
  if(!empty(s)||s.retired!=identity)return fault();
  if(op!=Op::generate)return release("retired");
  return start_from_empty(s.retired);
 }
public:
 explicit Broker(Native& backend,bool on,std::size_t cap=128,U timeout=1000):n(backend),enabled(on),capacity(cap),ttl(timeout){}
 Phase current()const{return phase;}
 U held_ticket()const{return ticket;}
 Result expire(U now){if(phase!=Phase::free&&phase!=Phase::quarantined&&now>=deadline)return fault();return refuse("unchanged");}
 Result begin(U who,U id,Op mode,Key k,U now){
  if(!enabled)return refuse("gate_off");
  expire(now); if(phase==Phase::quarantined)return refuse("blocked");if(phase!=Phase::free)return refuse("busy");
  if(who==0||id==0|| (mode==Op::generate?!key_ok(k):k!=Key::none)|| (mode!=Op::generate&&mode!=Op::idle&&mode!=Op::recovery))return refuse("invalid_request");
  if(ledger.count(id)||ledger.size()>=capacity||serial==std::numeric_limits<U>::max()||ttl==0||now>std::numeric_limits<U>::max()-ttl)return refuse("replay_or_capacity");
  ledger.insert(id);peer=who;request=id;ticket=++serial;deadline=now+ttl;op=mode;target=k;phase=Phase::acquired;
  const auto s=observe();if(!empty(s)&&!resident(s))return fault();initial=s;
  return r("acquired");
 }
 Result advance(U who,U t,U now){
  expire(now);if(!authorized(who,t))return refuse("stale_or_foreign");if(phase==Phase::quarantined)return r("blocked");
  if(phase==Phase::acquired){
   const auto s=observe(); if(!same(s,initial)||(!empty(s)&&!resident(s)))return fault();
   if(empty(s)){if(op!=Op::generate)return release("empty");return start_from_empty(s.retired);}
   identity=s.identity;prior=s.key;
   if(op==Op::recovery)return release("verified_idle");
   if(op==Op::generate&&s.key==target){phase=Phase::ready;return r("ready");}
   const auto a=retire(identity);if((a.outcome!=Outcome::accepted&&a.outcome!=Outcome::pending&&a.outcome!=Outcome::done)||a.identity!=identity)return fault();
   phase=Phase::retiring;return r("retiring");
  }
  if(phase==Phase::retiring){const auto s=observe();if(transitional(s,State::retiring,identity,prior))return r("retiring");return completed_retire(s);}
  if(phase==Phase::starting){const auto s=observe();if(transitional(s,State::starting,identity,target))return r("starting");if(!matches(s))return fault();phase=Phase::ready;return r("ready");}
  if(phase==Phase::ready)return r("ready");
  return refuse("invalid_phase");
 }
 Result dispatch(U who,U t,U now){
  expire(now);if(!authorized(who,t))return refuse("stale_or_foreign");if(phase==Phase::quarantined)return r("blocked");if(phase!=Phase::ready||op!=Op::generate)return refuse("invalid_phase");
  if(!matches(observe()))return fault();
  // Mark before crossing uncertain dispatch boundary; no second dispatch even on failed receipt.
  phase=Phase::dispatched;const auto a=send_generation(identity,request);
  if((a.outcome!=Outcome::accepted&&a.outcome!=Outcome::pending&&a.outcome!=Outcome::done)||a.identity!=identity)return fault();
  return r("dispatched");
 }
 Result poll(U who,U t,U now){
  expire(now);if(!authorized(who,t))return refuse("stale_or_foreign");if(phase==Phase::quarantined)return r("blocked");if(phase!=Phase::dispatched)return refuse("invalid_phase");
  auto s=observe();if(!matches(s)&&!busy_resident(s,identity,target))return fault();
  const auto a=completion(identity);if(a.identity!=identity)return fault();
  if(a.outcome==Outcome::pending){s=observe();if(!busy_resident(s,identity,target)&&!matches(s))return fault();return r("dispatched");}
  if(a.outcome!=Outcome::done||!matches(observe()))return fault();
  return release("completed");
 }
 Result cancel(U who,U t,U now){
  expire(now);if(!authorized(who,t))return refuse("stale_or_foreign");if(phase==Phase::quarantined)return r("blocked");
  if(phase==Phase::retiring||phase==Phase::starting)return fault(); // unknown asynchronous transition: no release
  if(phase==Phase::acquired){const auto s=observe();if(!same(s,initial)||(!empty(s)&&!resident(s)))return fault();return release("cancelled");}
  if(phase==Phase::ready){if(!matches(observe()))return fault();return release("cancelled");}
  if(phase!=Phase::dispatched)return refuse("invalid_phase");
  auto s=observe();if(!matches(s)&&!busy_resident(s,identity,target))return fault();
  const auto a=stop_generation(identity);if(a.outcome!=Outcome::done||a.identity!=identity||!matches(observe()))return fault();
  return release("cancelled");
 }
 Result disconnected(U who){if(phase!=Phase::free&&who==peer)return fault();return refuse("unchanged");}
};
}
