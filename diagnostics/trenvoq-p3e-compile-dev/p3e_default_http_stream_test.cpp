#include "json_sse_app.hpp"
#include <iostream>
#include <sstream>
#include <stdexcept>
using namespace p3e;
void req(bool v,const char* why){if(!v)throw std::runtime_error(why);}
std::string event(std::string choice,std::string id="chatcmpl-fixed",std::string alias="TRENVOQ_DIAG"){
    return "data: {\"id\":\""+id+"\",\"model\":\""+alias+"\",\"object\":\"chat.completion.chunk\",\"choices\":["+choice+"]}\n\n";
}
const std::string first=event(R"({"index":0,"delta":{"role":"assistant","content":null},"finish_reason":null})");
const std::string content=event(R"({"index":0,"delta":{"content":"\u041f\u0440\u0438\u0432\u0435\u0442","reasoning_content":null},"finish_reason":null})");
const std::string stop=event(R"({"index":0,"delta":{},"finish_reason":"stop"})");
const std::string usage="data: {\"id\":\"chatcmpl-fixed\",\"model\":\"TRENVOQ_DIAG\",\"choices\":[],\"usage\":{\"prompt_tokens\":22,\"completion_tokens\":5,\"total_tokens\":27},\"timings\":{\"prompt_ms\":2.4}}\n\n";
const std::string done="data: [DONE]\n\n";
const std::string payload=first+content+stop+usage+done;
std::string fixed(const std::string&body){return "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nContent-Length: "+std::to_string(body.size())+"\r\n\r\n"+body;}
std::string chunked(const std::string&body){
    std::string r="HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n";
    for(std::size_t i=0;i<body.size();i+=17){const auto b=body.substr(i,17);std::ostringstream o;o<<std::hex<<b.size();r+=o.str()+"\r\n"+b+"\r\n";}
    return r+"0\r\n\r\n";
}
bool http_sse(std::string_view wire,std::size_t split){
    Http h;Sse s("TRENVOQ_DIAG");std::size_t consumed=0;
    for(std::size_t i=0;i<wire.size();i+=split){
        if(!h.feed(wire.substr(i,split)))return false;
        if(h.headers_ready()){
            if(h.status()!=200||!h.content_is("text/event-stream"))return false;
            if(!s.feed(std::string_view(h.body()).substr(consumed)))return false;
            consumed=h.body().size();
        }
    }
    return h.eof()&&s.finish_http()&&s.content()=="\xd0\x9f\xd1\x80\xd0\xb8\xd0\xb2\xd0\xb5\xd1\x82"&&s.prompt_tokens()==22&&s.completion_tokens()==5;
}
int main(){
    const auto c=chunked(payload),f=fixed(payload);
    unsigned splits=0;
    for(std::size_t i=1;i<=128;++i){req(http_sse(c,i),"chunked split");req(http_sse(f,i),"fixed split");splits+=2;}
    const std::vector<std::string> bad_http={
        "HTTP/1.1 200 OK\r\nContent-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: 1\r\ncontent-length: 1\r\n\r\nx",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, chunked\r\n\r\n0\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: 1048577\r\n\r\n",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1;abc=def\r\nx\r\n0\r\n\r\n",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nx!\r\n0\r\n\r\n",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\nX: y\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: 1\r\nContent-Encoding: gzip\r\n\r\nx",
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\nx",
        c.substr(0,c.size()-1),
        c+"extra",
        "HTTP/1.1 200 OK\r\nContent-Length: 1\r\nFolded: x\r\n y\r\n\r\nx",
        "HTTP/1.1 100 Continue\r\nContent-Length: 0\r\n\r\n"
    };
    for(const auto&bad:bad_http){Http h;req(!h.feed(bad)||!h.eof(),"reject malformed HTTP");}
    const std::vector<std::string> bad_sse={
        first+content+done,first+content+stop+done,first+content+stop+usage,
        first+content+event(R"({"index":0,"delta":{},"finish_reason":"length"})")+usage+done,
        first+event(R"({"index":0,"delta":{"content":"x"},"finish_reason":null})","different")+stop+usage+done,
        first+event(R"({"index":0,"delta":{"content":"x"},"finish_reason":null})","chatcmpl-fixed","foreign")+stop+usage+done,
        first+event(R"({"index":0,"delta":{"reasoning_content":"hidden"},"finish_reason":null})")+stop+usage+done,
        first+event(R"({"index":0,"delta":{"tool_calls":[]},"finish_reason":null})")+stop+usage+done,
        first+content+stop+usage+usage+done,
        first+content+stop+"data: {\"id\":\"chatcmpl-fixed\",\"model\":\"TRENVOQ_DIAG\",\"choices\":[],\"usage\":{\"prompt_tokens\":22,\"completion_tokens\":65,\"total_tokens\":87}}\n\n"+done,
        payload+first,
        first+"data: {\"id\":\"a\",\"id\":\"b\"}\n\n"+stop+usage+done,
        first+event(R"({"index":0,"delta":{"content":"\ud800"},"finish_reason":null})")+stop+usage+done,
        first+event(std::string("{\"index\":0,\"delta\":{\"content\":\"")+"\xc0\x80"+"\"},\"finish_reason\":null}")+stop+usage+done
    };
    for(const auto&bad:bad_sse)req(!http_sse(fixed(bad),3),"reject malformed SSE");
    Json health;req(parse_json(R"({"status":"ok"})",health)&&health.get("status")&&health.get("status")->str("ok"),"health JSON");
    Json duplicate;req(!parse_json(R"({"status":"ok","status":"loading"})",duplicate),"duplicate JSON field");
    Http redirect;req(redirect.feed("HTTP/1.1 302 Found\r\nContent-Length: 0\r\n\r\n")&&redirect.done()&&redirect.status()!=200,"redirect caller deny");
    std::cout<<"P3C_PORTABLE_HTTP_PASS split_vectors="<<splits<<" bad_http="<<bad_http.size()<<" bad_sse="<<bad_sse.size()<<" json_controls=2 redirect_control=1 no_windows=true\n";
}
