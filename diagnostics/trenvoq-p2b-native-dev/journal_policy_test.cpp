#include "journal_policy.hpp"
#include <iostream>
#include <stdexcept>
using namespace p2;
void require(bool v){if(!v)throw std::runtime_error("portable policy");}
int main(){
    State s;Event header{Kind::header,1,magic};require(s.apply(header));require(s.can_open());
    auto open=transition(s,Kind::open);open.epoch=open.seq;require(s.apply(open));require(!s.can_open());
    require(!s.apply(open));
    auto spawn=transition(s,Kind::spawn_intent);spawn.generation=spawn.seq;require(s.apply(spawn));require(!s.apply(transition(s,Kind::clean)));
    auto req=operation(s,Kind::prepared,7,8,9,0,11,s.seq+1);require(s.apply(req));
    auto consume=operation(s,Kind::consumed,7,8,9,0,11,req.ticket);
    for(unsigned mask=1;mask<64;++mask){
        auto bad=consume;
        if(mask&1u)++bad.principal;
        if(mask&2u)++bad.chat;
        if(mask&4u)++bad.root;
        if(mask&8u)++bad.ordinal;
        if(mask&16u)++bad.digest;
        if(mask&32u)++bad.ticket;
        State copy=s;require(!copy.apply(bad));
    }
    require(!s.apply(transition(s,Kind::retired)));require(s.apply(consume));
    require(!s.apply(operation(s,Kind::consumed,7,8,9,0,11,req.ticket)));
    require(!s.apply(operation(s,Kind::cancelled,7,8,9,0,11,req.ticket)));
    require(!s.apply(transition(s,Kind::retired)));require(s.apply(operation(s,Kind::complete,7,8,9,0,11,req.ticket)));
    auto retired=transition(s,Kind::retired);auto wrong=retired;++wrong.generation;require(!s.apply(wrong));require(s.apply(retired));require(s.apply(transition(s,Kind::clean)));require(s.can_open());
    open=transition(s,Kind::open);open.epoch=open.seq;require(s.apply(open));
    require(!s.apply(operation(s,Kind::prepared,7,8,9,0,11,s.seq+1)));
    require(!s.apply(operation(s,Kind::prepared,7,8,9,0,12,s.seq+1)));
    for(U i=1;i<capacity;++i){auto n=operation(s,Kind::prepared,7,8,9,i,11,s.seq+1);require(s.apply(n));require(s.apply(operation(s,Kind::cancelled,7,8,9,i,11,n.ticket)));}
    require(!s.apply(operation(s,Kind::prepared,7,8,9,capacity,11,s.seq+1)));
    for(std::size_t i=0;i<width;++i){auto b=encode(req);b[i]^=1;Event e;require(!decode(b,e));}
    Event e;require(decode(encode(req),e)&&same_request(req,e)&&e.seq==req.seq&&e.kind==req.kind);
    std::cout<<"P2B_PORTABLE_PASS identity_negative=63 corruption_bytes=88 capacity=8 no_windows=true\n";
}
