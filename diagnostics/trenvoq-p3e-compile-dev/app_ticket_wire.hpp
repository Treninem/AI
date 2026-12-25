#pragma once
#include "json_sse.hpp"
#include <algorithm>
#include <set>
namespace p3d {
constexpr std::size_t frame_cap=16383;
struct Ticket {
    std::string root,chat,message,key,wire;
    // Exact decoded caller semantics; wire holds full original serialized bytes.
    p3c::Json payload;
    std::size_t max_tokens=0;
};
inline bool fields(const p3c::Json& j,std::initializer_list<const char*> keys){
    if(j.kind!=p3c::JKind::object||j.object.size()!=keys.size())return false;
    for(const auto* k:keys)if(!j.get(k))return false;
    return true;
}
inline bool nonempty(const p3c::Json* j,std::size_t cap){
    return j&&j->kind==p3c::JKind::string&&!j->text.empty()&&j->text.size()<=cap&&j->text.find('\0')==std::string::npos;
}
inline bool ascii_hex32(const std::string& s){
    return s.size()==32&&std::all_of(s.begin(),s.end(),[](char c){return (c>='0'&&c<='9')||(c>='a'&&c<='f');});
}
inline bool parse_app_ticket(std::string_view wire,Ticket& out){
    if(wire.empty()||wire.size()>frame_cap||wire.find_first_of("\r\n")!=std::string_view::npos)return false;
    p3c::Json j;
    if(!p3c::parse_json(wire,j)||!fields(j,{"root_id","chat_id","message_id","ordinal","key","payload","stall_timeout","total_timeout","response_bytes"}))return false;
    const auto *r=j.get("root_id"),*c=j.get("chat_id"),*m=j.get("message_id"),*ord=j.get("ordinal"),*k=j.get("key"),*p=j.get("payload");
    if(!nonempty(r,32)||!ascii_hex32(r->text)||!nonempty(c,128)||!nonempty(m,128)||!nonempty(k,16)||
       (!k->str("fixture_a")&&!k->str("fixture_b"))||ord->kind!=p3c::JKind::number||ord->text!="0")return false;
    // This captures the observed actual narrow P3a composer shape, not a generic
    // API, arbitrary tool actions or real R2 admission.
    if(!fields(*p,{"model","messages","temperature","max_tokens","stream","return_progress","reasoning_effort"})||
       !p->get("model")->str("AuroraFox-Core")||
       p->get("stream")->kind!=p3c::JKind::boolean||p->get("stream")->text!="true"||
       p->get("return_progress")->kind!=p3c::JKind::boolean||p->get("return_progress")->text!="true"||
       !p->get("reasoning_effort")->str("none"))return false;
    const auto* messages=p->get("messages");const auto* temperature=p->get("temperature");
    if(messages->kind!=p3c::JKind::array||messages->array.size()!=2||
       temperature->kind!=p3c::JKind::number||temperature->text!="0.2")return false;
    for(std::size_t i=0;i<messages->array.size();++i){
        const auto& msg=messages->array[i];
        if(!fields(msg,{"role","content"})||!msg.get("role")->str(i==0?"system":"user")||!nonempty(msg.get("content"),8192))return false;
    }
    const auto* tokens=p->get("max_tokens");
    std::size_t n=0;
    if(tokens->kind!=p3c::JKind::number||!p3c::number(tokens->text,10,128,n)||n==0)return false;
    const auto* stall=j.get("stall_timeout");const auto* total=j.get("total_timeout");const auto* bytes=j.get("response_bytes");
    if(stall->kind!=p3c::JKind::number||(stall->text!="90.0"&&stall->text!="90")||
       total->kind!=p3c::JKind::number||(total->text!="0.0"&&total->text!="0")||
       bytes->kind!=p3c::JKind::number||bytes->text!="4194304")return false;
    out={r->text,c->text,m->text,k->text,std::string(wire),*p,n};return true;
}
enum class RealGate { incompatible_legacy_limits, no_durable_full_identity };
inline RealGate real_gate(const Ticket& t){
    // Exact observed test has 128 vs R2 64 completion tokens; app total=0
    // and response cap=4MiB vs native120s and body1MiB. Never silently clamp.
    // Even lower numbers do not bypass the missing full durable identity map.
    if(t.max_tokens>64)return RealGate::incompatible_legacy_limits;
    return RealGate::no_durable_full_identity;
}
} // namespace p3d
