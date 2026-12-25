#pragma once
#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <map>
#include <vector>
namespace p3e {
constexpr std::size_t header_cap=16384, wire_cap=2097152, body_cap=1048576;
inline std::string lower(std::string_view s){std::string r;for(char c:s)r.push_back(c>='A'&&c<='Z'?static_cast<char>(c-'A'+'a'):c);return r;}
inline std::string_view trim(std::string_view s){while(!s.empty()&&(s.front()==' '||s.front()=='\t'))s.remove_prefix(1);while(!s.empty()&&(s.back()==' '||s.back()=='\t'))s.remove_suffix(1);return s;}
inline bool token_char(char c){return (c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||std::string_view("!#$%&'*+-.^_`|~").find(c)!=std::string_view::npos;}
inline bool number(std::string_view s,unsigned base,std::size_t cap,std::size_t& out){
    if(s.empty())return false;
    std::size_t v=0;
    for(char c:s){
        unsigned n=255;
        if(c>='0'&&c<='9')n=static_cast<unsigned>(c-'0');
        else if(c>='a'&&c<='f')n=static_cast<unsigned>(c-'a'+10);
        else if(c>='A'&&c<='F')n=static_cast<unsigned>(c-'A'+10);
        if(n>=base||n>cap||v>(cap-n)/base)return false;
        v=v*base+n;
    }
    out=v;return true;
}
class Http final {
    enum class Phase {headers,length,chunk_size,chunk_data,chunk_crlf,trailer,done,failed};
    Phase phase_=Phase::headers;
    std::string buffer_,body_,content_type_;
    std::size_t wire_=0,left_=0;
    const std::size_t response_cap_,transport_cap_;
    unsigned status_=0;
    const char* error_="";
    bool fail(const char* e){phase_=Phase::failed;error_=e;return false;}
    bool parse_headers(std::string_view h){
        const auto first=h.find("\r\n");if(first==std::string_view::npos)return fail("status_line");
        const auto status=h.substr(0,first);
        if(status.size()<12||(status.substr(0,9)!="HTTP/1.1 "&&status.substr(0,9)!="HTTP/1.0 ")||(status.size()>12&&status[12]!=' '))return fail("status_line");
        std::size_t code=0;if(!number(status.substr(9,3),10,599,code)||code<200)return fail("status_code");
        status_=static_cast<unsigned>(code);
        std::map<std::string,std::string> seen;
        std::size_t pos=first+2;
        while(pos<h.size()){
            const auto next=h.find("\r\n",pos);
            const auto line=h.substr(pos,next==std::string_view::npos?h.size()-pos:next-pos);
            if(line.empty())return fail("empty_header");
            const auto colon=line.find(':');if(colon==std::string_view::npos||colon==0)return fail("bad_header");
            const auto name=line.substr(0,colon);
            for(char c:name)if(!token_char(c))return fail("bad_header_name");
            const auto value=trim(line.substr(colon+1));
            for(char c:value)if(static_cast<unsigned char>(c)<32u&&c!='\t')return fail("bad_header_value");
            const auto key=lower(name);
            // Reject repeated framing/content/status-sensitive fields; unrelated
            // duplicate headers are not used by this narrow decoder.
            if(key=="content-length"||key=="transfer-encoding"||key=="content-type"||key=="content-encoding"||key=="upgrade"){
                if(!seen.emplace(key,lower(value)).second)return fail("duplicate_header");
            }
            if(next==std::string_view::npos)break;
            pos=next+2;
        }
        if(seen.count("upgrade")|| (seen.count("content-encoding")&&seen.at("content-encoding")!="identity"))return fail("encoding_upgrade");
        if(seen.count("content-type"))content_type_=seen.at("content-type");
        const bool length=seen.count("content-length")!=0,chunked=seen.count("transfer-encoding")!=0;
        if(length==chunked)return fail("ambiguous_or_unframed_body");
        if(length){
            if(!number(seen.at("content-length"),10,response_cap_,left_))return fail("length");
            phase_=left_?Phase::length:Phase::done;
        }else{
            if(seen.at("transfer-encoding")!="chunked")return fail("transfer_encoding");
            phase_=Phase::chunk_size;
        }
        return true;
    }
    bool take_body(std::size_t n){
        if(n>response_cap_-body_.size())return fail("body_cap");
        body_.append(buffer_,0,n);buffer_.erase(0,n);left_-=n;return true;
    }
public:
    explicit Http(std::size_t response_limit=body_cap):response_cap_(response_limit),transport_cap_(response_limit<=4194304u?response_limit*2u:0u){if(!response_cap_||!transport_cap_)fail("invalid_response_budget");}
    bool feed(std::string_view b){
        if(phase_==Phase::failed)return false;
        if(phase_==Phase::done)return b.empty()?true:fail("trailing_bytes");
        if(b.size()>transport_cap_-wire_)return fail("wire_cap");
        wire_+=b.size();buffer_.append(b);
        while(true){
            switch(phase_){
            case Phase::headers:{
                const auto end=buffer_.find("\r\n\r\n");
                if(end==std::string::npos)return buffer_.size()<=header_cap?true:fail("header_cap");
                if(end+4>header_cap)return fail("header_cap");
                if(!parse_headers(std::string_view(buffer_).substr(0,end)))return false;
                buffer_.erase(0,end+4);break;}
            case Phase::length:
            case Phase::chunk_data:{
                const auto n=std::min(left_,buffer_.size());
                if(!take_body(n))return false;
                if(left_)return true;
                phase_=phase_==Phase::length?Phase::done:Phase::chunk_crlf;break;}
            case Phase::chunk_size:{
                const auto end=buffer_.find("\r\n");
                if(end==std::string::npos)return buffer_.size()<=16u?true:fail("chunk_line");
                if(end>16u||!number(std::string_view(buffer_).substr(0,end),16,response_cap_-body_.size(),left_))return fail("chunk_size");
                buffer_.erase(0,end+2);phase_=left_?Phase::chunk_data:Phase::trailer;break;}
            case Phase::chunk_crlf:
                if(buffer_.size()<2u)return true;
                if(buffer_.substr(0,2)!="\r\n")return fail("chunk_crlf");
                buffer_.erase(0,2);phase_=Phase::chunk_size;break;
            case Phase::trailer:
                if(buffer_.size()<2u)return true;
                // Stock narrow diagnostic: no trailers or chunk extensions.
                if(buffer_.substr(0,2)!="\r\n")return fail("trailer");
                buffer_.erase(0,2);phase_=Phase::done;break;
            case Phase::done:return buffer_.empty()?true:fail("trailing_bytes");
            case Phase::failed:return false;
            }
        }
    }
    bool eof(){return phase_==Phase::done?true:fail("truncated_http");}
    bool done()const{return phase_==Phase::done;}
    bool headers_ready()const{return phase_!=Phase::headers&&phase_!=Phase::failed;}
    unsigned status()const{return status_;}
    bool content_is(std::string_view mime)const{
        const auto semicolon=content_type_.find(';');return trim(std::string_view(content_type_).substr(0,semicolon))==mime;
    }
    const std::string& body()const{return body_;}
    const char* error()const{return error_;}
};
} // namespace p3e
