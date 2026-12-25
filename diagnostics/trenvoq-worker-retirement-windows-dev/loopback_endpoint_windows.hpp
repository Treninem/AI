#pragma once
#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h> // before windows.h
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <cstddef>
#include <cstdint>
#include <vector>
#include "retirement_policy.hpp"
namespace p1 {
class Winsock final {
    bool ok_=false;
public:
    Winsock(){WSADATA d{};ok_=WSAStartup(MAKEWORD(2,2),&d)==0; if(ok_&&d.wVersion!=MAKEWORD(2,2)){WSACleanup();ok_=false;}}
    ~Winsock(){if(ok_)WSACleanup();}
    Winsock(const Winsock&)=delete;Winsock& operator=(const Winsock&)=delete;
    bool ok()const{return ok_;}
};
class Socket final {
    SOCKET s_=INVALID_SOCKET;
public:
    Socket()=default;explicit Socket(SOCKET s):s_(s){}
    Socket(const Socket&)=delete;Socket& operator=(const Socket&)=delete;
    Socket(Socket&&x)noexcept:s_(x.s_){x.s_=INVALID_SOCKET;}
    Socket& operator=(Socket&&x)noexcept{if(this!=&x){reset();s_=x.s_;x.s_=INVALID_SOCKET;}return *this;}
    ~Socket(){reset();}
    bool valid()const{return s_!=INVALID_SOCKET;}
    SOCKET get()const{return s_;}
    void reset(){if(valid())closesocket(s_);s_=INVALID_SOCKET;}
};
// Actual fixture only: never expose arbitrary port/address/command from a user.
inline Socket exclusive_loopback_bind(std::uint16_t port, int* error=nullptr) {
    if(error)*error=0;
    Socket s(socket(AF_INET,SOCK_STREAM,IPPROTO_TCP));if(!s.valid()){if(error)*error=WSAGetLastError();return {};}
    BOOL yes=TRUE;if(setsockopt(s.get(),SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<const char*>(&yes),static_cast<int>(sizeof(yes)))!=0){if(error)*error=WSAGetLastError();return {};}
    sockaddr_in a{};a.sin_family=AF_INET;a.sin_port=htons(port);a.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    if(bind(s.get(),reinterpret_cast<const sockaddr*>(&a),static_cast<int>(sizeof(a)))!=0){if(error)*error=WSAGetLastError();return {};}
    return s;
}
inline std::uint16_t bound_port(const Socket&s){sockaddr_in a{};int n=static_cast<int>(sizeof(a));if(!s.valid()||getsockname(s.get(),reinterpret_cast<sockaddr*>(&a),&n)!=0||n!=static_cast<int>(sizeof(a)))return 0;return ntohs(a.sin_port);}
struct Listener {DWORD pid=0;bool exact_ipv4=false;};
struct Table {bool ok=false;std::vector<Listener> matching;};
inline bool fetch_table(ULONG family,std::vector<unsigned char>& bytes) {
    DWORD size=0;DWORD rc=GetExtendedTcpTable(nullptr,&size,FALSE,family,TCP_TABLE_OWNER_PID_LISTENER,0);
    if(rc!=ERROR_INSUFFICIENT_BUFFER || size==0 || size>16u*1024u*1024u)return false;
    for(unsigned attempt=0;attempt<4;++attempt){
        if(size==0||size>16u*1024u*1024u)return false;
        bytes.resize(static_cast<std::size_t>(size));DWORD returned=size;
        rc=GetExtendedTcpTable(bytes.data(),&returned,FALSE,family,TCP_TABLE_OWNER_PID_LISTENER,0);
        if(rc==NO_ERROR){if(returned>size)return false;bytes.resize(static_cast<std::size_t>(returned));return true;}
        if(rc!=ERROR_INSUFFICIENT_BUFFER)return false;size=returned;
    }
    return false;
}
inline Table listeners(std::uint16_t port) {
    Table t; if(port==0)return t;
    std::vector<unsigned char> bytes;
    if(!fetch_table(AF_INET,bytes)||bytes.size()<offsetof(MIB_TCPTABLE_OWNER_PID,table))return t;
    const auto*v4=reinterpret_cast<const MIB_TCPTABLE_OWNER_PID*>(bytes.data());
    const auto limit=(bytes.size()-offsetof(MIB_TCPTABLE_OWNER_PID,table))/sizeof(MIB_TCPROW_OWNER_PID);
    if(static_cast<std::size_t>(v4->dwNumEntries)>limit)return t;
    for(DWORD i=0;i<v4->dwNumEntries;++i){const auto&r=v4->table[i];if(ntohs(static_cast<u_short>(r.dwLocalPort))==port){if(r.dwState!=static_cast<DWORD>(MIB_TCP_STATE_LISTEN))return t;t.matching.push_back({r.dwOwningPid,r.dwLocalAddr==htonl(INADDR_LOOPBACK)});}}
    if(!fetch_table(AF_INET6,bytes)||bytes.size()<offsetof(MIB_TCP6TABLE_OWNER_PID,table))return t;
    const auto*v6=reinterpret_cast<const MIB_TCP6TABLE_OWNER_PID*>(bytes.data());
    const auto limit6=(bytes.size()-offsetof(MIB_TCP6TABLE_OWNER_PID,table))/sizeof(MIB_TCP6ROW_OWNER_PID);
    if(static_cast<std::size_t>(v6->dwNumEntries)>limit6)return t;
    // Any IPv6 listener on the selected port lies outside our exact IPv4
    // loopback fixture contract (including dual-stack wildcard).
    for(DWORD i=0;i<v6->dwNumEntries;++i){const auto&r=v6->table[i];if(ntohs(static_cast<u_short>(r.dwLocalPort))==port){if(r.dwState!=static_cast<DWORD>(MIB_TCP_STATE_LISTEN))return t;t.matching.push_back({r.dwOwningPid,false});}}
    t.ok=true;return t;
}
// Listener-only observation. This is NOT a same-socket authenticated HTTP
// transport. Only the matching port is examined; foreign PID is never opened
// for termination. A query-only process handle verifies membership of OUR job.
struct EndpointTrace { bool table_ok=false; std::size_t matching=0; DWORD pid=0; bool exact_ipv4=false; DWORD open_error=0; bool alive=false, info=false, member=false, second_ok=false, stable=false; };
inline Endpoint observe_endpoint(std::uint16_t port,HANDLE own_job,EndpointTrace* trace=nullptr) {
    if(trace)*trace={};
    const auto t=listeners(port);if(trace){trace->table_ok=t.ok;trace->matching=t.matching.size();if(t.matching.size()==1){trace->pid=t.matching[0].pid;trace->exact_ipv4=t.matching[0].exact_ipv4;}}if(!t.ok)return Endpoint::unknown;
    if(t.matching.empty())return Endpoint::clear;
    if(t.matching.size()!=1 || !t.matching[0].exact_ipv4 || t.matching[0].pid==0 || !own_job)return Endpoint::foreign;
    const DWORD pid=t.matching[0].pid;
    HANDLE h=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION|SYNCHRONIZE,FALSE,pid);if(!h){if(trace)trace->open_error=GetLastError();return Endpoint::unknown;}
    BOOL member=FALSE;FILETIME birth{},ex{},ke{},us{};
    const bool alive=GetProcessId(h)==pid&&WaitForSingleObject(h,0)==WAIT_TIMEOUT&&GetProcessTimes(h,&birth,&ex,&ke,&us)!=0;
    const bool info=alive&&IsProcessInJob(h,own_job,&member)!=0;
    const auto second=listeners(port);FILETIME birth2{};
    const bool stable=info&&second.ok&&second.matching.size()==1&&second.matching[0].exact_ipv4&&second.matching[0].pid==pid&&WaitForSingleObject(h,0)==WAIT_TIMEOUT&&GetProcessTimes(h,&birth2,&ex,&ke,&us)!=0&&CompareFileTime(&birth,&birth2)==0;
    if(trace){trace->alive=alive;trace->info=info;trace->member=member!=FALSE;trace->second_ok=second.ok;trace->stable=stable;}
    CloseHandle(h);
    if(!stable)return Endpoint::unknown;
    return member?Endpoint::owned:Endpoint::foreign;
}
// A fresh exclusive bind is a last admission observation, not an atomic
// reservation across CreateProcess/listener bind. Real transport needs its own
// exact native identity and same-connected-socket qualification.
inline bool endpoint_clear_probe(std::uint16_t port,int* error=nullptr) {
    if(port==0)return false;
    auto s=exclusive_loopback_bind(port,error);if(!s.valid())return false;
    const auto t=listeners(port);return t.ok&&t.matching.empty();
}
} // namespace p1
#endif
