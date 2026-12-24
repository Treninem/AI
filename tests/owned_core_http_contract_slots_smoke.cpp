#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_http_contract.h"
#include <iostream>
using namespace trenvoq_core_worker;
static bool fragmented(const std::string &wire,const std::string &expected,size_t cap,size_t step){CoreHttpBodyDecoder d(cap);std::string out,chunk;for(size_t i=0;i<wire.size();i+=step){if(!d.feed(std::string_view(wire).substr(i,step),chunk))return false;out+=chunk;}return d.done()&&!d.bad()&&out==expected;}
static bool rejected(const std::string &wire,size_t cap){CoreHttpBodyDecoder d(cap);std::string out;return !d.feed(wire,out)&&d.bad();}
int main(){std::string req;const std::string key(64,'a');
 if(!fixed_core_request(CoreEndpoint::health,8766,key,"",req)||req.find("GET /health HTTP/1.1\r\n")!=0||req.find("Authorization: Bearer "+key)==std::string::npos)return 1;
 if(!fixed_core_request(CoreEndpoint::chat,8766,key,"{\"x\":\"я\"}",req)||req.find("POST /v1/chat/completions HTTP/1.1")!=0||req.find("Content-Length: 10\r\n")==std::string::npos)return 2;
 if(!fixed_core_request(CoreEndpoint::apply_template,8766,key,"{}",req)||req.find("POST /apply-template HTTP/1.1")!=0)return 3;
 if(!fixed_core_request(CoreEndpoint::tokenize,8766,key,"{}",req)||req.find("POST /tokenize HTTP/1.1")!=0)return 4;
 if(!fixed_core_request(CoreEndpoint::slots,8766,key,"",req)||req.find("GET /slots HTTP/1.1")!=0||req.find("Content-Length:")!=std::string::npos||fixed_core_request(CoreEndpoint::slots,8766,key,"{}",req))return 11;
 if(fixed_core_request(static_cast<CoreEndpoint>(99),8766,key,"{}",req)||fixed_core_request(CoreEndpoint::chat,0,key,"{}",req)||fixed_core_request(CoreEndpoint::chat,8766,"bad\r\n", "{}",req)||fixed_core_request(CoreEndpoint::health,8766,key,"{}",req)||fixed_core_request(CoreEndpoint::chat,8766,key,std::string(512*1024+1,'x'),req))return 5;
 const std::string length="HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello";
 const std::string sse="HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Type: text/event-stream\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n";
 for(size_t n=1;n<80;++n)if(!fragmented(length,"hello",5,n)||!fragmented(sse,"abcde",5,n))return 6;
 if(!fragmented("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n","",10,1))return 7;
 for(const auto &wire:{"HTTP/1.1 302 Found\r\nContent-Length: 0\r\n\r\n","HTTP/1.1 2000 Bad\r\nContent-Length: 0\r\n\r\n","HTTP/1.1 200 OK\r\nContent-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\n","HTTP/1.1 200 OK\r\nContent-Length: 1\r\nContent-Length: 1\r\n\r\n","HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 1\r\n\r\n","HTTP/1.1 200 OK\r\n\r\n","HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nFFFFFFFFFFFFFFFFFFFFFFFF\r\n","HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\rX","HTTP/1.1 200 OK\r\nContent-Length: 1\r\n\r\nabc","HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\n"})if(!rejected(wire,5))return 8;
 CoreHttpBodyDecoder truncated(5);std::string chunk;if(!truncated.feed("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nab",chunk)||truncated.done())return 9;
 if(!rejected("HTTP/1.1 200 OK\r\nX-A: "+std::string(16385,'x'),5))return 10;
 std::cout<<"OWNED_CORE_HTTP_CONTRACT_PASS fixed_endpoints=true auth_header=true fragmented_length_chunked=true limits=true malformed_refused=true\n";
}
