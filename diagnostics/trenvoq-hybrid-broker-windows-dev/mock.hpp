#pragma once
#include "broker.hpp"
#include <vector>
#include <stdexcept>
namespace dev {
struct Mock final:Native {
 Snapshot s{State::empty,0,false,true,true,false,true,0,0,Key::none};
 U next=10; unsigned observes=0,starts=0,retires=0,dispatches=0,polls=0,cancels=0;std::vector<std::string> events;
 bool hold_retire=false,hold_start=false,hold_completion=false,bad_retire=false,bad_start=false,bad_dispatch=false,bad_completion=false,bad_cancel=false,throw_observe=false,throw_dispatch=false;
 Snapshot observe()override{++observes;if(throw_observe)throw std::runtime_error("mock observation exception");return s;}
 void warm(Key k,U identity){s={State::resident,1,false,true,true,true,false,identity,0,k};next=identity+1;}
 void finish_retire(){const U old=s.identity;s={State::empty,0,false,true,true,false,true,0,old,Key::none};}
 void finish_start(){s.state=State::resident;s.idle=s.ready=true;}
 Receipt retire(U id)override{++retires;events.push_back("retire");if(id!=s.identity||bad_retire)return {Outcome::failed,id+1};s.state=State::retiring;s.ready=s.idle=false;if(!hold_retire)finish_retire();return {Outcome::accepted,id};}
 Receipt start(Key k)override{++starts;events.push_back("start");if(bad_start||!empty(s))return {Outcome::failed,0};const U id=next++;s={State::starting,1,false,true,false,false,false,id,0,k};if(!hold_start)finish_start();return {Outcome::accepted,id};}
 Receipt dispatch(U id,U)override{++dispatches;events.push_back("dispatch");if(throw_dispatch)throw std::runtime_error("mock dispatch exception after boundary");if(bad_dispatch)return {Outcome::failed,id};if(!resident(s)||s.identity!=id)return {Outcome::failed,id};s.idle=false;return {Outcome::accepted,id};}
 Receipt completion(U id)override{++polls;events.push_back("poll");if(bad_completion)return {Outcome::failed,id};if(id!=s.identity)return {Outcome::failed,id};if(hold_completion)return {Outcome::pending,id};s.idle=true;return {Outcome::done,id};}
 Receipt cancel(U id)override{++cancels;events.push_back("cancel");if(bad_cancel||id!=s.identity)return {Outcome::failed,id};s.idle=true;return {Outcome::done,id};}
};
}
