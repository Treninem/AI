#pragma once
#include "app_ticket_wire.hpp" // exact P3d input parser namespace p3c
#include "json_sse_app.hpp"    // separate derivative namespace p3e
#include <initializer_list>
namespace p3e {
constexpr std::size_t context_tokens=4096; // exact R2 engine context flag
constexpr std::size_t app_response_bytes=4194304; // observed actual P3d shared bound
constexpr std::size_t diagnostic_total_ms=120000; // explicitly authorized transport deadline, R2
constexpr std::size_t diagnostic_stall_ms=90000;
struct Request {
    std::string root,chat,message,key,wire,body,alias;
    std::size_t max_tokens=0,stall_ms=0,total_ms=0,response_bytes=0;
};
inline std::string quote(std::string_view s){
    std::string out="\"";
    constexpr char hex[]="0123456789abcdef";
    for(unsigned char c:s){
        if(c=='"'||c=='\\'){out.push_back('\\');out.push_back(static_cast<char>(c));}
        else if(c<32u){out+="\\u00";out.push_back(hex[c>>4]);out.push_back(hex[c&15u]);}
        else out.push_back(static_cast<char>(c));
    }out+='"';return out;
}
inline std::string serialize(const p3c::Json& j){
    using K=p3c::JKind;
    if(j.kind==K::string)return quote(j.text);
    if(j.kind==K::number||j.kind==K::boolean)return j.text;
    if(j.kind==K::null_value)return "null";
    std::string s=j.kind==K::array?"[":"{";bool first=true;
    if(j.kind==K::array){for(const auto& item:j.array){if(!first)s+=',';first=false;s+=serialize(item);}s+=']';}
    else{for(const auto& item:j.object){if(!first)s+=',';first=false;s+=quote(item.first)+':'+serialize(item.second);}s+='}';}
    return s;
}
inline bool exact_number(const p3c::Json* v,std::string_view integral,std::string_view decimal){
    return v&&v->kind==p3c::JKind::number&&(v->text==integral||v->text==decimal);
}
inline bool build_request(std::string_view wire,Request& out){
    // No implicit deadline fix: caller must explicitly supply finite R2
    // diagnostic total in envelope before admission. Original total=0 rejected.
    p3c::Json j;if(wire.empty()||wire.size()>p3d::frame_cap||wire.find_first_of("\r\n")!=std::string_view::npos||
        !p3c::parse_json(wire,j)||!p3d::fields(j,{"root_id","chat_id","message_id","ordinal","key","payload","stall_timeout","total_timeout","response_bytes"}))return false;
    const auto *r=j.get("root_id"),*c=j.get("chat_id"),*m=j.get("message_id"),*ord=j.get("ordinal"),*k=j.get("key"),*p=j.get("payload");
    if(!p3d::nonempty(r,32)||!p3d::ascii_hex32(r->text)||!p3d::nonempty(c,128)||!p3d::nonempty(m,128)||
        !p3d::nonempty(k,16)||(!k->str("fixture_a")&&!k->str("fixture_b"))||!exact_number(ord,"0","0"))return false;
    if(!exact_number(j.get("stall_timeout"),"90","90.0")||!exact_number(j.get("total_timeout"),"120","120.0")||
        !exact_number(j.get("response_bytes"),"4194304","4194304"))return false;
    if(!p3d::fields(*p,{"model","messages","temperature","max_tokens","stream","return_progress","reasoning_effort"})||
        !p->get("model")->str("AuroraFox-Core")||
        p->get("stream")->kind!=p3c::JKind::boolean||p->get("stream")->text!="true"||
        p->get("return_progress")->kind!=p3c::JKind::boolean||p->get("return_progress")->text!="true"||
        !p->get("reasoning_effort")->str("none"))return false;
    const auto* msgs=p->get("messages");const auto* temperature=p->get("temperature");
    if(msgs->kind!=p3c::JKind::array||msgs->array.size()!=2||!exact_number(temperature,"0.2","0.2"))return false;
    for(std::size_t i=0;i<msgs->array.size();++i){
        const auto& item=msgs->array[i];if(!p3d::fields(item,{"role","content"})||!item.get("role")->str(i==0?"system":"user")||
            !p3d::nonempty(item.get("content"),8192))return false;
    }
    const auto* tokens=p->get("max_tokens");std::size_t n=0;
    if(tokens->kind!=p3c::JKind::number||!p3c::number(tokens->text,10,context_tokens,n)||!n)return false;
    const std::string alias=k->str("fixture_a")?"TRENVOQ_DIAG_A":"TRENVOQ_DIAG_B";
    // Deliberate, auditable projection: retain all app shared fields / decoded
    // message strings / token request, replace only selected model alias and
    // add R2 required usage,no-cache,disable thinking (app explicitly none).
    auto body=*p;body.object.at("model").text=alias;
    p3c::Json extra;
    if(!p3c::parse_json(R"({"stream_options":{"include_usage":true},"cache_prompt":false,"chat_template_kwargs":{"enable_thinking":false}})",extra))return false;
    for(const auto& item:extra.object)if(!body.object.emplace(item.first,item.second).second)return false;
    auto serialized=serialize(body);
    // Exact R2 send limit includes headers; actual size also verified natively
    // after constructing authorization header. Never truncate.
    if(serialized.size()>=16384u)return false;
    out={r->text,c->text,m->text,k->text,std::string(wire),std::move(serialized),alias,n,diagnostic_stall_ms,diagnostic_total_ms,app_response_bytes};return true;
}
class Response final {
    Http http_;Sse sse_;std::size_t consumed_=0;bool failed_=false,finished_=false;
public:
    explicit Response(const Request& r):http_(r.response_bytes),sse_(r.alias,r.response_bytes,r.max_tokens,context_tokens){}
    bool feed(std::string_view bytes){
        if(failed_||finished_)return false;
        if(!http_.feed(bytes)){failed_=true;return false;}
        if(http_.headers_ready()){
            if(http_.status()!=200||!http_.content_is("text/event-stream")||!sse_.feed(std::string_view(http_.body()).substr(consumed_))){failed_=true;return false;}
            consumed_=http_.body().size();
        }return true;
    }
    bool framing_done()const{return http_.done()&&!failed_;}
    bool finish_exact_eof(){
        if(failed_||finished_||!http_.eof()||!sse_.finish_http()||sse_.content().empty()){failed_=true;return false;}
        finished_=true;return true;
    }
    void cancel(){failed_=true;}
    // No output before exact HTTP/SSE/EOF. Native additionally requires durable
    // completion and R3 retirement before issuing an app transport receipt.
    const std::string* validated_sse()const{return finished_&&!failed_?&http_.body():nullptr;}
    const std::string* visible()const{return finished_&&!failed_?&sse_.content():nullptr;}
    std::size_t visible_so_far()const{return sse_.content().size();}
    std::size_t prompt_tokens()const{return sse_.prompt_tokens();}
    std::size_t completion_tokens()const{return sse_.completion_tokens();}
};
} // namespace p3e
