#pragma once
#include "full_ticket_journal.hpp"
#include "journal_policy.hpp"
namespace p3e {
// P2 principal/chat constants are a private namespace; surrogate identifier
// is the monotonic full ticket seq, NOT a hash of any app identity. P2 fields
// are never the authority for app identity; the full journal is.
constexpr p2::U low_principal=7,low_chat=8;
inline p2::Event low_prepare(const p2::State&s,const Identity&i){
    return p2::operation(s,p2::Kind::prepared,low_principal,low_chat,i.ticket,i.ordinal,i.ticket,i.ticket);
}
inline bool clean_pair(const FullState& full,const p2::State& low){
    if(!full.clean()||!low.can_open()||full.latest().size()!=low.ops.size())return false;
    for(std::size_t j=0;j<full.latest().size();j++){
        const auto& f=full.latest()[j];const auto& p=low.ops[j];
        if(f.phase!=Phase::clean||p.kind!=p2::Kind::complete||p.principal!=low_principal||p.chat!=low_chat||
            p.root!=f.id.ticket||p.digest!=f.id.ticket||p.ticket!=f.id.ticket||p.ordinal!=f.id.ordinal||p.epoch!=f.id.epoch||p.generation!=f.id.generation)return false;
    }return true;
}
inline bool binding_matches(const FullState& full,const p2::State& low,const Identity&i,Phase phase,p2::Kind kind){
    if(full.latest().empty()||low.ops.empty()||full.latest().back().phase!=phase||!same_identity(full.latest().back().id,i))return false;
    const auto& p=low.ops.back();
    return p.kind==kind&&p.principal==low_principal&&p.chat==low_chat&&p.root==i.ticket&&p.digest==i.ticket&&p.ticket==i.ticket&&p.ordinal==i.ordinal&&
        p.epoch==i.epoch&&p.generation==i.generation&&low.epoch==i.epoch&&low.generation==i.generation;
}
}
