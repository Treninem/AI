#include "app_bridge.hpp"
#include <fstream>
#include <sstream>
#include <iostream>
namespace {
std::string replace(std::string s,std::string_view a,std::string_view b){
    auto at=s.find(a);if(at==std::string::npos)throw 1;s.replace(at,a.size(),b);return s;
}
std::string make_sse(std::string_view alias,unsigned n){
    const std::string prefix="data: {\"id\":\"synthetic-1\",\"model\":"+p3e::quote(alias)+",\"choices\":[";
    return prefix+"{\"index\":0,\"delta\":{\"content\":\"проверка\"},\"finish_reason\":null}]}\n\n"+
        prefix+"{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n"+
        prefix+"],\"usage\":{\"prompt_tokens\":100,\"completion_tokens\":"+std::to_string(n)+",\"total_tokens\":"+std::to_string(n+100)+"}}\n\ndata: [DONE]\n\n";
}
std::string make_many(std::string_view alias,unsigned n){
    const std::string prefix="data: {\"id\":\"synthetic-many\",\"model\":"+p3e::quote(alias)+",\"choices\":[";
    std::string out;
    for(unsigned i=0;i<n;++i)out+=prefix+"{\"index\":0,\"delta\":{\"content\":\"x\"},\"finish_reason\":null}]}\n\n";
    out+=prefix+"{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n"+
        prefix+"],\"usage\":{\"prompt_tokens\":100,\"completion_tokens\":"+std::to_string(n)+",\"total_tokens\":"+std::to_string(n+100)+"}}\n\ndata: [DONE]\n\n";
    return out;
}
std::string http(const std::string&s,bool chunked){
    std::string out="HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n";
    if(!chunked)return out+"Content-Length: "+std::to_string(s.size())+"\r\n\r\n"+s;
    out+="Transfer-Encoding: chunked\r\n\r\n";
    for(std::size_t i=0;i<s.size();i+=17){const auto part=s.substr(i,17);std::ostringstream o;o<<std::hex<<part.size();out+=o.str()+"\r\n"+part+"\r\n";}
    return out+"0\r\n\r\n";
}
bool feed(p3e::Response& r,const std::string& data,std::size_t split){
    return r.feed(std::string_view(data).substr(0,split))&&r.feed(std::string_view(data).substr(split));
}
}
int main(int argc,char**argv){
    if(argc!=2)return 1;
    std::ifstream f(argv[1],std::ios::binary);std::string original((std::istreambuf_iterator<char>(f)),{});
    p3e::Request q;if(original.empty()||p3e::build_request(original,q))return 2;
    auto exact=replace(original,"\"total_timeout\":0.0","\"total_timeout\":120.0");
    if(!p3e::build_request(exact,q)||q.max_tokens!=128||q.wire!=exact)return 3;
    p3c::Json before,after,projected;
    if(!p3c::parse_json(original,before)||!p3c::parse_json(exact,after)||!p3c::parse_json(q.body,projected))return 4;
    if(p3e::serialize(*before.get("payload"))!=p3e::serialize(*after.get("payload")))return 5;
    for(const auto& item:before.get("payload")->object)if(item.first!="model"&&p3e::serialize(item.second)!=p3e::serialize(*projected.get(item.first.c_str())))return 6;
    unsigned split_cases=0;
    for(unsigned token:{128u,256u,2048u}){
        auto wire=replace(exact,"\"max_tokens\":128","\"max_tokens\":"+std::to_string(token));
        if(!p3e::build_request(wire,q)||q.max_tokens!=token)return 7;
        auto raw=make_sse(q.alias,token);
        for(bool chunked:{false,true}){
            auto data=http(raw,chunked);
            for(std::size_t i=0;i<=data.size();++i){
                p3e::Response r(q);
                if(!feed(r,data,i)||r.validated_sse()||!r.framing_done()||!r.finish_exact_eof()||
                    !r.validated_sse()||*r.validated_sse()!=raw||!r.visible()||*r.visible()!="проверка"||r.completion_tokens()!=token)return 8;
                ++split_cases;
            }
        }
        // cancellation after partial/complete framing never releases SSE.
        auto data=http(raw,true);p3e::Response partial(q);
        if(!partial.feed(std::string_view(data).substr(0,data.size()/2)))return 9;
        partial.cancel();if(partial.feed(std::string_view(data).substr(data.size()/2))||partial.finish_exact_eof()||partial.validated_sse())return 10;
        p3e::Response late(q);if(!late.feed(data))return 11;late.cancel();if(late.finish_exact_eof()||late.validated_sse())return 12;
    }
    unsigned many_cases=0;
    for(unsigned token:{128u,256u,2048u}){
        auto wire=replace(exact,"\"max_tokens\":128","\"max_tokens\":"+std::to_string(token));
        if(!p3e::build_request(wire,q))return 18;
        const auto raw=make_many(q.alias,token);
        for(bool chunked:{false,true})for(std::size_t step:{7u,8192u}){
            const auto data=http(raw,chunked);p3e::Response r(q);
            for(std::size_t off=0;off<data.size();off+=step)if(!r.feed(std::string_view(data).substr(off,step)))return 19;
            if(r.validated_sse()||!r.finish_exact_eof()||!r.validated_sse()||*r.validated_sse()!=raw||!r.visible()||r.visible()->size()!=token)return 20;
            ++many_cases;
        }
    }
    if(!p3e::build_request(exact,q))return 21;
    // More than original R2 1MiB body, but less than actual app 4MiB budget.
    // Comment keepalive bytes are not visible content or additional token usage.
    std::string large;
    for(unsigned n=0;n<1100;n++)large+=":"+std::string(1024,'x')+"\n";
    large+=make_sse(q.alias,128);
    p3e::Response big(q);auto big_http=http(large,false);
    for(std::size_t off=0;off<big_http.size();off+=8192)if(!big.feed(std::string_view(big_http).substr(off,8192)))return 22;
    if(!big.finish_exact_eof()||!big.validated_sse()||*big.validated_sse()!=large||large.size()<=1048576u)return 23;
    p3e::Response oversize(q);
    if(oversize.feed("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: 4194305\r\n\r\n")||oversize.validated_sse())return 24;
    if(!p3e::build_request(exact,q))return 13;
    unsigned rejects=0;
    auto good=make_sse(q.alias,128);
    for(const auto& bad:{make_sse(q.alias,129),make_sse("foreign",128),replace(good,"\"stop\"","\"length\""),
                         replace(good,"\"total_tokens\":228","\"total_tokens\":229"),replace(good,"data: [DONE]\n\n",""),good+"data: [DONE]\n\n"}){
        p3e::Response r(q);if(r.feed(http(bad,false))&&r.finish_exact_eof())return 14;if(r.validated_sse())return 15;++rejects;
    }
    auto data=http(good,true);p3e::Response eof(q);
    if(!eof.feed(std::string_view(data).substr(0,data.size()-1))||eof.finish_exact_eof()||eof.validated_sse())return 16;
    ++rejects;
    for(const auto& bad:{replace(exact,"\"max_tokens\":128","\"max_tokens\":4097"),replace(exact,"\"max_tokens\":128","\"max_tokens\":-1"),
                         replace(exact,"\"total_timeout\":120.0","\"total_timeout\":0.0"),replace(exact,"\"response_bytes\":4194304","\"response_bytes\":0")}){
        if(p3e::build_request(bad,q))return 17;
        ++rejects;
    }
    std::cout<<"P3E_ACTUAL_CAPTURE_RESPONSE_PASS exact_payload=true original_unbounded_refused=true split_cases="<<split_cases<<" completion_budgets=128,256,2048 many_event_fragment_cases="<<many_cases<<" body_over_1MiB=true 4MiB_overflow_refused=true cancel_cases=6 negative="<<rejects<<" actual_model=false\n";
}
