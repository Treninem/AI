#pragma once
#include "http_stream_app.hpp"
#include <utility>
namespace p3e {
inline bool utf8_valid(std::string_view s){
    for(std::size_t i=0;i<s.size();){
        const auto a=static_cast<unsigned char>(s[i++]);if(a<128)continue;
        unsigned n=0,v=0,min=0;
        if(a>=0xc2&&a<=0xdf){n=1;v=a&31u;min=128;}
        else if(a>=0xe0&&a<=0xef){n=2;v=a&15u;min=2048;}
        else if(a>=0xf0&&a<=0xf4){n=3;v=a&7u;min=65536;}
        else return false;
        if(s.size()-i<n)return false;
        for(unsigned j=0;j<n;++j){const auto b=static_cast<unsigned char>(s[i++]);if((b&0xc0u)!=0x80u)return false;v=(v<<6)|(b&63u);}
        if(v<min||v>0x10ffffu||(v>=0xd800u&&v<=0xdfffu))return false;
    }
    return true;
}
inline void utf8_append(std::string& out,unsigned v){
    if(v<128)out.push_back(static_cast<char>(v));
    else if(v<2048){out.push_back(static_cast<char>(0xc0u|(v>>6)));out.push_back(static_cast<char>(0x80u|(v&63u)));}
    else if(v<65536){out.push_back(static_cast<char>(0xe0u|(v>>12)));out.push_back(static_cast<char>(0x80u|((v>>6)&63u)));out.push_back(static_cast<char>(0x80u|(v&63u)));}
    else{out.push_back(static_cast<char>(0xf0u|(v>>18)));out.push_back(static_cast<char>(0x80u|((v>>12)&63u)));out.push_back(static_cast<char>(0x80u|((v>>6)&63u)));out.push_back(static_cast<char>(0x80u|(v&63u)));}
}
enum class JKind {null_value,string,number,boolean,array,object};
struct Json {
    JKind kind=JKind::null_value;std::string text;std::vector<Json> array;std::map<std::string,Json> object;
    const Json* get(const char* k)const {const auto it=object.find(k);return kind==JKind::object&&it!=object.end()?&it->second:nullptr;}
    bool str(std::string_view s)const{return kind==JKind::string&&text==s;}
};
class JsonParser final {
    std::string_view s_;std::size_t p_=0,nodes_=0;
    char peek()const{return p_<s_.size()?s_[p_]:'\0';}
    bool take(char c){if(peek()!=c||p_>=s_.size())return false;++p_;return true;}
    void ws(){while(p_<s_.size()&&(peek()==' '||peek()=='\r'||peek()=='\n'||peek()=='\t'))++p_;}
    bool literal(std::string_view t){if(s_.substr(p_,t.size())!=t)return false;p_+=t.size();return true;}
    bool hex4(unsigned&v){if(s_.size()-p_<4)return false;std::size_t x=0;if(!number(s_.substr(p_,4),16,65535,x))return false;p_+=4;v=static_cast<unsigned>(x);return true;}
    bool text(std::string&out){
        if(!take('"'))return false;
        while(p_<s_.size()){
            const char c=s_[p_++];
            if(c=='"')return utf8_valid(out);
            if(static_cast<unsigned char>(c)<32u)return false;
            if(c!='\\'){out.push_back(c);continue;}
            if(p_>=s_.size())return false;
            switch(s_[p_++]){
            case '"':out.push_back('"');break;case '\\':out.push_back('\\');break;case '/':out.push_back('/');break;
            case 'b':out.push_back('\b');break;case 'f':out.push_back('\f');break;case 'n':out.push_back('\n');break;case 'r':out.push_back('\r');break;case 't':out.push_back('\t');break;
            case 'u':{
                unsigned v=0;if(!hex4(v))return false;
                if(v>=0xd800u&&v<=0xdbffu){unsigned lo=0;if(!literal("\\u")||!hex4(lo)||lo<0xdc00u||lo>0xdfffu)return false;v=0x10000u+((v-0xd800u)<<10)+(lo-0xdc00u);}
                else if(v>=0xdc00u&&v<=0xdfffu)return false;
                utf8_append(out,v);break;}
            default:return false;
            }
        }
        return false;
    }
    bool digits(){const auto begin=p_;while(peek()>='0'&&peek()<='9')++p_;return p_>begin;}
    bool num(Json&out){
        const auto begin=p_;take('-');
        if(!take('0')){if(peek()<'1'||peek()>'9'||!digits())return false;}
        if(take('.')&&!digits())return false;
        if(take('e')||take('E')){if(!take('+'))take('-');if(!digits())return false;}
        out.kind=JKind::number;out.text=std::string(s_.substr(begin,p_-begin));return true;
    }
    bool value(Json&out,unsigned depth){
        ws();if(depth>32u||++nodes_>4096u)return false;
        if(peek()=='"'){out.kind=JKind::string;return text(out.text);}
        if(take('{')){
            out.kind=JKind::object;ws();if(take('}'))return true;
            do{
                ws();std::string key;Json v;
                if(!text(key))return false;
                ws();if(!take(':')||!value(v,depth+1)||!out.object.emplace(std::move(key),std::move(v)).second)return false;
                ws();if(take('}'))return true;
            }while(take(','));return false;
        }
        if(take('[')){
            out.kind=JKind::array;ws();if(take(']'))return true;
            do{Json v;if(!value(v,depth+1))return false;out.array.push_back(std::move(v));ws();if(take(']'))return true;}while(take(','));return false;
        }
        if(literal("null"))return true;
        if(literal("true")){out.kind=JKind::boolean;out.text="true";return true;}
        if(literal("false")){out.kind=JKind::boolean;out.text="false";return true;}
        return num(out);
    }
public:
    explicit JsonParser(std::string_view s):s_(s){}
    bool parse(Json&out){if(s_.size()>body_cap||!value(out,0))return false;ws();return p_==s_.size();}
};
inline bool parse_json(std::string_view s,Json&out){return JsonParser(s).parse(out);}
class Sse final {
    std::string pending_,frame_,id_,content_,finish_;
    bool done_=false,failed_=false,usage_=false;
    std::size_t total_=0,frames_=0,prompt_=0,completion_=0;
    const std::string expected_alias_;
    const std::size_t response_cap_,completion_cap_,context_cap_;
    const char* error_="";
    bool fail(const char* e){failed_=true;error_=e;return false;}
    bool event(){
        if(frame_.empty())return true;
        std::string data=std::move(frame_);frame_.clear();
        if(done_)return fail("after_done");
        if(++frames_>4096u)return fail("frame_cap");
        if(data=="[DONE]"){
            if(finish_!="stop"||content_.empty()||!usage_)return fail("incomplete_finish");
            done_=true;return true;
        }
        Json obj;if(!parse_json(data,obj)||obj.kind!=JKind::object||obj.get("error"))return fail("json");
        const Json* id=obj.get("id"),*model=obj.get("model"),*choices=obj.get("choices");
        if(!id||id->kind!=JKind::string||id->text.empty()||id->text.size()>256||!model||!model->str(expected_alias_)||!choices||choices->kind!=JKind::array)return fail("identity");
        if(id_.empty())id_=id->text;
        if(id_!=id->text)return fail("id_changed");
        if(choices->array.empty()){
            const Json* usage=obj.get("usage");
            if(finish_.empty()||usage_||!usage||usage->kind!=JKind::object)return fail("usage");
            const Json *p=usage->get("prompt_tokens"),*c=usage->get("completion_tokens"),*t=usage->get("total_tokens");
            std::size_t total=0;
            if(!p||!c||!t||p->kind!=JKind::number||c->kind!=JKind::number||t->kind!=JKind::number||
               !number(p->text,10,context_cap_,prompt_)||!number(c->text,10,completion_cap_,completion_)||!number(t->text,10,context_cap_+completion_cap_,total)||
               total!=prompt_+completion_||!completion_)return fail("usage_values");
            usage_=true;return true;
        }
        if(choices->array.size()!=1||!finish_.empty())return fail("choices");
        const Json& choice=choices->array[0];const Json* index=choice.get("index"),*delta=choice.get("delta"),*finish=choice.get("finish_reason");
        if(!index||index->kind!=JKind::number||index->text!="0"||!delta||delta->kind!=JKind::object||!finish)return fail("choice");
        if(const auto* role=delta->get("role");role&&!role->str("assistant"))return fail("role");
        if(delta->get("tool_calls")||delta->get("function_call"))return fail("tool");
        if(const auto* reasoning=delta->get("reasoning_content");reasoning&&reasoning->kind!=JKind::null_value&&!reasoning->str(""))return fail("reasoning");
        if(const auto* content=delta->get("content");content&&content->kind!=JKind::null_value){
            if(content->kind!=JKind::string||content->text.size()>response_cap_-content_.size())return fail("content");
            content_+=content->text;
        }
        if(finish->kind!=JKind::null_value){
            if(!finish->str("stop"))return fail("finish_not_stop");
            finish_=finish->text;
        }
        return true;
    }
    bool line(std::string_view l){
        if(!l.empty()&&l.back()=='\r')l.remove_suffix(1);
        if(l.empty())return event();
        if(done_)return fail("after_done_line");
        if(l.front()==':')return true;
        if(l.substr(0,5)!="data:")return fail("unknown_sse_field");
        l.remove_prefix(5);if(!l.empty()&&l.front()==' ')l.remove_prefix(1);
        if(!frame_.empty())frame_.push_back('\n');
        frame_.append(l);return frame_.size()<=std::min(body_cap,response_cap_)?true:fail("frame_cap_bytes");
    }
public:
    explicit Sse(std::string alias,std::size_t response_limit=body_cap,std::size_t completion_limit=64,std::size_t context_limit=4096):expected_alias_(std::move(alias)),response_cap_(response_limit),completion_cap_(completion_limit),context_cap_(context_limit){if(!response_limit||response_limit>4194304u||!completion_limit||completion_limit>context_limit||context_limit!=4096u)fail("invalid_generation_budget");}
    bool feed(std::string_view bytes){
        if(failed_)return false;
        if(bytes.size()>response_cap_-total_)return fail("sse_cap");
        total_+=bytes.size();pending_.append(bytes);
        for(;;){
            const auto lf=pending_.find('\n');if(lf==std::string::npos)break;
            if(!line(std::string_view(pending_).substr(0,lf)))return false;
            pending_.erase(0,lf+1);
        }
        return true;
    }
    bool finish_http(){return !failed_&&done_&&pending_.empty()&&frame_.empty();}
    const std::string& content()const{return content_;}
    std::size_t prompt_tokens()const{return prompt_;}
    std::size_t completion_tokens()const{return completion_;}
    const char* error()const{return error_;}
};
} // namespace p3e
