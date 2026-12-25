#pragma once
#if defined(_WIN32)
#include "owned_core_worker_windows_p1.h"
#include "tuple_policy.hpp"
namespace p3 {
inline bool tuple_from_socket(SOCKET sock,std::uint16_t expected_port,Tuple&out){
    if(sock==INVALID_SOCKET||expected_port==0)return false;
    sockaddr_in local{},remote{};int ln=static_cast<int>(sizeof(local)),rn=static_cast<int>(sizeof(remote));
    if(getsockname(sock,reinterpret_cast<sockaddr*>(&local),&ln)!=0||getpeername(sock,reinterpret_cast<sockaddr*>(&remote),&rn)!=0||
       ln!=static_cast<int>(sizeof(local))||rn!=static_cast<int>(sizeof(remote))||local.sin_family!=AF_INET||remote.sin_family!=AF_INET||
       local.sin_addr.s_addr!=htonl(INADDR_LOOPBACK)||remote.sin_addr.s_addr!=htonl(INADDR_LOOPBACK)||ntohs(remote.sin_port)!=expected_port)return false;
    out={local.sin_addr.s_addr,remote.sin_addr.s_addr,local.sin_port,remote.sin_port};return out.local_port!=0;
}
inline bool tcp_rows(const Tuple& client,std::vector<Row>& rows){
    DWORD size=0;DWORD rc=GetExtendedTcpTable(nullptr,&size,FALSE,AF_INET,TCP_TABLE_OWNER_PID_ALL,0);
    if(rc!=ERROR_INSUFFICIENT_BUFFER||size==0||size>16u*1024u*1024u)return false;
    std::vector<unsigned char> bytes;
    for(unsigned attempt=0;attempt<4;++attempt){
        if(size==0||size>16u*1024u*1024u)return false;
        bytes.resize(static_cast<std::size_t>(size));DWORD returned=size;
        rc=GetExtendedTcpTable(bytes.data(),&returned,FALSE,AF_INET,TCP_TABLE_OWNER_PID_ALL,0);
        if(rc==NO_ERROR){
            if(returned>size||returned<offsetof(MIB_TCPTABLE_OWNER_PID,table))return false;
            const auto*t=reinterpret_cast<const MIB_TCPTABLE_OWNER_PID*>(bytes.data());
            const auto limit=(static_cast<std::size_t>(returned)-offsetof(MIB_TCPTABLE_OWNER_PID,table))/sizeof(MIB_TCPROW_OWNER_PID);
            if(static_cast<std::size_t>(t->dwNumEntries)>limit)return false;
            rows.clear();
            for(DWORD i=0;i<t->dwNumEntries;++i){
                const auto&r=t->table[i];
                const Tuple tuple{r.dwLocalAddr,r.dwRemoteAddr,static_cast<std::uint16_t>(r.dwLocalPort),static_cast<std::uint16_t>(r.dwRemotePort)};
                if(same(tuple,client)||same(tuple,reverse(client)))rows.push_back({tuple,r.dwOwningPid,r.dwState==static_cast<DWORD>(MIB_TCP_STATE_ESTAB)});
            }
            return true;
        }
        if(rc!=ERROR_INSUFFICIENT_BUFFER)return false;
        size=returned;
    }
    return false;
}
inline Verdict observed_peer(SOCKET sock,const trenvoq_core_worker::OwnedCoreWorker&w,std::uint16_t port,DWORD pid,const FILETIME&birth){
    // No adoption: require held R3 root exact image, job and birth before
    // and after table observation. Descendant-only listener is not admitted.
    if(!w.matches_root_receipt(pid,birth)||!w.live_identity())return Verdict::foreign_or_ambiguous;
    Tuple before{},after{};
    if(!tuple_from_socket(sock,port,before))return Verdict::foreign_or_ambiguous;
    std::vector<Row> rows;
    if(!tcp_rows(before,rows))return Verdict::foreign_or_ambiguous;
    const auto verdict=check(before,rows,GetCurrentProcessId(),pid);
    if(!tuple_from_socket(sock,port,after)||!same(before,after)||!w.matches_root_receipt(pid,birth)||!w.live_identity())return Verdict::foreign_or_ambiguous;
    return verdict;
}
inline bool verified_peer(SOCKET sock,const trenvoq_core_worker::OwnedCoreWorker&w,std::uint16_t port,DWORD pid,const FILETIME&birth){
    const ULONGLONG deadline=GetTickCount64()+1000u;
    do{
        const auto v=observed_peer(sock,w,port,pid,birth);
        if(v==Verdict::verified)return true;
        if(v!=Verdict::missing)return false;
        Sleep(10);
    }while(GetTickCount64()<deadline);
    return false;
}
inline p1::Socket connect_loopback_fixture(std::uint16_t port){
    if(port==0)return {};
    p1::Socket sock(socket(AF_INET,SOCK_STREAM,IPPROTO_TCP));if(!sock.valid())return {};
    u_long nonblocking=1;
    if(ioctlsocket(sock.get(),FIONBIO,&nonblocking)!=0)return {};
    sockaddr_in remote{};remote.sin_family=AF_INET;remote.sin_addr.s_addr=htonl(INADDR_LOOPBACK);remote.sin_port=htons(port);
    if(connect(sock.get(),reinterpret_cast<const sockaddr*>(&remote),static_cast<int>(sizeof(remote)))!=0){
        if(WSAGetLastError()!=WSAEWOULDBLOCK)return {};
        fd_set writable,exceptional;FD_ZERO(&writable);FD_ZERO(&exceptional);FD_SET(sock.get(),&writable);FD_SET(sock.get(),&exceptional);
        timeval timeout{};timeout.tv_sec=1;
        if(select(0,nullptr,&writable,&exceptional,&timeout)<=0)return {};
        int error=0,len=static_cast<int>(sizeof(error));
        if(getsockopt(sock.get(),SOL_SOCKET,SO_ERROR,reinterpret_cast<char*>(&error),&len)!=0||error!=0)return {};
    }
    nonblocking=0;if(ioctlsocket(sock.get(),FIONBIO,&nonblocking)!=0)return {};
    const DWORD ms=2000;
    if(setsockopt(sock.get(),SOL_SOCKET,SO_RCVTIMEO,reinterpret_cast<const char*>(&ms),static_cast<int>(sizeof(ms)))!=0||
       setsockopt(sock.get(),SOL_SOCKET,SO_SNDTIMEO,reinterpret_cast<const char*>(&ms),static_cast<int>(sizeof(ms)))!=0)return {};
    return sock;
}
} // namespace p3
#endif
