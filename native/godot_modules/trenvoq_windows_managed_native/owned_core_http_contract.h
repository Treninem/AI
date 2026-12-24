#ifndef TRENVOQ_OWNED_CORE_HTTP_CONTRACT_H
#define TRENVOQ_OWNED_CORE_HTTP_CONTRACT_H
#include <algorithm>
#include <cstddef>
#include <limits>
#include <string>
#include <string_view>
namespace trenvoq_core_worker {
// No raw URL/method/headers accepted. Key remains internal to owned worker.
enum class CoreEndpoint { health,chat,apply_template,tokenize,slots };
inline bool fixed_core_request(CoreEndpoint endpoint,unsigned port,std::string_view key,std::string_view json,std::string &out) {
    out.clear();
    if(port==0||port>65535||key.size()!=64||key.find_first_not_of("0123456789abcdef")!=std::string_view::npos||json.size()>512u*1024u)return false;
    std::string_view path,method="POST";
    switch(endpoint){
        case CoreEndpoint::health:path="/health";method="GET";if(!json.empty())return false;break;
        case CoreEndpoint::slots:path="/slots";method="GET";if(!json.empty())return false;break;
        case CoreEndpoint::chat:path="/v1/chat/completions";break;
        case CoreEndpoint::apply_template:path="/apply-template";break;
        case CoreEndpoint::tokenize:path="/tokenize";break;
        default:return false;
    }
    if(method!="GET"&&(json.empty()||json.front()!='{'||json.back()!='}'||json.find('\0')!=std::string_view::npos))return false;
    // JSON body is framed by exact bytes. Caller is responsible for JSON
    // semantic schema/permission checks, never a generic HTTP API.
    out=std::string(method)+" "+std::string(path)+" HTTP/1.1\r\nHost: 127.0.0.1:"+std::to_string(port)+"\r\nAuthorization: Bearer "+std::string(key)+"\r\nConnection: keep-alive\r\nAccept: application/json, text/event-stream\r\n";
    if(method!="GET")out+="Content-Type: application/json\r\nContent-Length: "+std::to_string(json.size())+"\r\n";
    out+="\r\n";out.append(json);return true;
}
inline std::string lower_ascii(std::string_view v){std::string out(v);for(char &c:out)if(c>='A'&&c<='Z')c=static_cast<char>(c-'A'+'a');return out;}
inline std::string_view trim_ascii(std::string_view v){while(!v.empty()&&(v.front()==' '||v.front()=='\t'))v.remove_prefix(1);while(!v.empty()&&(v.back()==' '||v.back()=='\t'))v.remove_suffix(1);return v;}
inline bool bounded_uint(std::string_view s,unsigned base,size_t max,size_t &out){
    if(s.empty())return false;
    out=0;
    for(char c:s){unsigned digit=0;if(c>='0'&&c<='9')digit=static_cast<unsigned>(c-'0');else if(base==16&&c>='a'&&c<='f')digit=static_cast<unsigned>(c-'a'+10);else if(base==16&&c>='A'&&c<='F')digit=static_cast<unsigned>(c-'A'+10);else return false;
        if(digit>=base||digit>max||out>(max-digit)/base)return false;
        out=out*base+digit;
    }
    return true;
}
// Pull transport delivers only bounded decoded body chunks. Does not parse
// SSE semantics (existing progress parser must still reject heartbeats as
// progress), redirects, decompression or arbitrary HTTP protocol features.
class CoreHttpBodyDecoder final {
    enum class State { header,length_body,chunk_size,chunk_body,chunk_cr,chunk_lf,final_cr,final_lf,done,bad };
    State state_=State::header;
    const size_t cap_;
    size_t body_=0,remaining_=0;
    std::string scratch_;
    bool parse_header(){
        auto first=scratch_.find("\r\n");
        if(first==std::string::npos)return false;
        std::string_view status(scratch_.data(),first);
        if(status.size()<12||status.substr(0,12)!="HTTP/1.1 200"||(status.size()>12&&status[12]!=' '))return false;
        bool length=false,chunked=false,encoding=false;
        size_t expected=0,at=first+2;unsigned fields=0;
        while(at<scratch_.size()){
            auto end=scratch_.find("\r\n",at);if(end==std::string::npos)return false;
            if(end==at)break;
            if(++fields>128)return false;
            std::string_view line(scratch_.data()+at,end-at);
            auto colon=line.find(':');if(colon==std::string_view::npos||colon==0)return false;
            const auto key=line.substr(0,colon);
            for(char c:key)if(!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='-'||c=='_'))return false;
            const auto value=trim_ascii(line.substr(colon+1));
            for(unsigned char c:value)if(c<32&&c!='\t')return false;
            auto name=lower_ascii(key);
            if(name=="content-length"){
                if(length||!bounded_uint(value,10,cap_,expected))return false;
                length=true;
            }else if(name=="transfer-encoding"){
                if(chunked||lower_ascii(value)!="chunked")return false;
                chunked=true;
            }else if(name=="content-encoding"){
                if(encoding||lower_ascii(value)!="identity")return false;
                encoding=true;
            }
            at=end+2;
        }
        if(length==chunked)return false; // require exactly one framing mode
        if(chunked)state_=State::chunk_size;
        else{remaining_=expected;state_=remaining_?State::length_body:State::done;}
        return true;
    }
public:
    explicit CoreHttpBodyDecoder(size_t cap):cap_(cap){if(cap==0||cap>16u*1024u*1024u)state_=State::bad;}
    bool done()const{return state_==State::done;}
    bool bad()const{return state_==State::bad;}
    size_t decoded_bytes()const{return body_;}
    bool feed(std::string_view input,std::string &decoded){
        decoded.clear();if(bad()||input.size()>64u*1024u){state_=State::bad;return false;}
        size_t at=0;
        while(at<input.size()){
            if(state_==State::done||state_==State::bad){state_=State::bad;decoded.clear();return false;}
            if(state_==State::header){
                if(scratch_.size()>=16u*1024u){state_=State::bad;break;}
                scratch_.push_back(input[at++]);
                if(scratch_.size()>=4&&scratch_.compare(scratch_.size()-4,4,"\r\n\r\n")==0){
                    if(!parse_header()){state_=State::bad;break;}scratch_.clear();
                }
            }else if(state_==State::length_body||state_==State::chunk_body){
                const size_t count=(std::min)(remaining_,input.size()-at);
                if(count>cap_-body_){state_=State::bad;break;}
                decoded.append(input.substr(at,count));at+=count;body_+=count;remaining_-=count;
                if(remaining_==0)state_=state_==State::length_body?State::done:State::chunk_cr;
            }else if(state_==State::chunk_size){
                if(scratch_.size()>=32){state_=State::bad;break;}
                char c=input[at++];scratch_.push_back(c);
                if(c=='\n'){
                    if(scratch_.size()<2||scratch_[scratch_.size()-2]!='\r'||!bounded_uint(std::string_view(scratch_).substr(0,scratch_.size()-2),16,cap_-body_,remaining_)){state_=State::bad;break;}
                    scratch_.clear();state_=remaining_?State::chunk_body:State::final_cr;
                }
            }else{
                const char expect=(state_==State::chunk_cr||state_==State::final_cr)?'\r':'\n';
                if(input[at++]!=expect){state_=State::bad;break;}
                switch(state_){case State::chunk_cr:state_=State::chunk_lf;break;case State::chunk_lf:state_=State::chunk_size;break;case State::final_cr:state_=State::final_lf;break;case State::final_lf:state_=State::done;break;default:state_=State::bad;break;}
            }
        }
        if(bad()){decoded.clear();return false;}return true;
    }
};
}
#endif
