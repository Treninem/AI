#pragma once
#include <cstdint>
#include <vector>
namespace p3 {
struct Tuple {std::uint32_t local_addr=0,remote_addr=0;std::uint16_t local_port=0,remote_port=0;};
inline bool same(const Tuple&a,const Tuple&b){return a.local_addr==b.local_addr&&a.remote_addr==b.remote_addr&&a.local_port==b.local_port&&a.remote_port==b.remote_port;}
inline Tuple reverse(const Tuple&t){return {t.remote_addr,t.local_addr,t.remote_port,t.local_port};}
struct Row {Tuple tuple;std::uint32_t pid=0;bool established=false;};
enum class Verdict {verified,missing,foreign_or_ambiguous};
inline Verdict check(const Tuple& client,const std::vector<Row>& rows,std::uint32_t client_pid,std::uint32_t root_pid){
    if(!client_pid||!root_pid||client_pid==root_pid||!client.local_port||!client.remote_port||same(client,reverse(client)))return Verdict::foreign_or_ambiguous;
    unsigned c=0,s=0;
    for(const auto&r:rows){
        if(same(r.tuple,client)){
            if(!r.established||r.pid!=client_pid||++c!=1)return Verdict::foreign_or_ambiguous;
        }else if(same(r.tuple,reverse(client))){
            if(!r.established||r.pid!=root_pid||++s!=1)return Verdict::foreign_or_ambiguous;
        }
    }
    return c==1&&s==1?Verdict::verified:Verdict::missing;
}
}
