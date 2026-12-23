#ifndef TRENVOQ_OWNED_CORE_WORKER_LISTENER_WINDOWS_H
#define TRENVOQ_OWNED_CORE_WORKER_LISTENER_WINDOWS_H
// Standalone internal proof. Include before windows.h in its own .cpp.
// This is not a generic PID lookup or socket API exposed to GDScript.
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <windows.h>
#include <iphlpapi.h>
#include <cstddef>
#include <vector>
#include "owned_core_worker_windows.h"
#ifdef _MSC_VER
#pragma comment(lib,"iphlpapi.lib")
#pragma comment(lib,"ws2_32.lib")
#endif
namespace trenvoq_core_worker {
// This helper consumes only a retained OwnedCoreWorker, never an arbitrary
// PID. TCP table is bounded and fails closed on unstable/unsupported reads.
inline bool read_tcp_owner_table(TCP_TABLE_CLASS type,std::vector<MIB_TCPROW_OWNER_PID> &rows) {
    rows.clear();
    constexpr DWORD max_bytes=16u*1024u*1024u;
    DWORD size=0;
    DWORD result=GetExtendedTcpTable(nullptr,&size,FALSE,AF_INET,type,0);
    if(result!=ERROR_INSUFFICIENT_BUFFER||size<offsetof(MIB_TCPTABLE_OWNER_PID,table)||size>max_bytes)return false;
    for(int attempt=0;attempt<3;++attempt){
        std::vector<unsigned char> data(size);
        DWORD actual=size;
        result=GetExtendedTcpTable(data.data(),&actual,FALSE,AF_INET,type,0);
        if(result==ERROR_INSUFFICIENT_BUFFER){if(actual<=size||actual>max_bytes)return false;size=actual;continue;}
        if(result!=NO_ERROR||actual>size||actual<offsetof(MIB_TCPTABLE_OWNER_PID,table))return false;
        const auto *table=reinterpret_cast<const MIB_TCPTABLE_OWNER_PID*>(data.data());
        const size_t max_rows=(actual - offsetof(MIB_TCPTABLE_OWNER_PID,table))/sizeof(MIB_TCPROW_OWNER_PID);
        if(table->dwNumEntries>max_rows)return false;
        rows.assign(table->table,table->table+table->dwNumEntries);return true;
    }
    return false;
}
inline bool exact_ipv4_loopback(DWORD address){return ntohl(address)==0x7f000001u;}
inline unsigned port_number(DWORD port){return ntohs(static_cast<u_short>(port&0xffffu));}
inline bool owns_loopback_listener(const OwnedCoreWorker &worker,unsigned server_port) {
    if(server_port==0||server_port>65535||!worker.live_identity())return false;
    const DWORD pid=worker.pid();
    std::vector<MIB_TCPROW_OWNER_PID> rows;
    if(!read_tcp_owner_table(TCP_TABLE_OWNER_PID_LISTENER,rows))return false;
    unsigned matches=0;
    for(const auto &row:rows){
        if(port_number(row.dwLocalPort)!=server_port)continue;
        // Exact IPv4 loopback only. Refuse wildcard, foreign or duplicate
        // same-port rows even if one row would otherwise match.
        if(row.dwState!=MIB_TCP_STATE_LISTEN||!exact_ipv4_loopback(row.dwLocalAddr)||row.dwOwningPid!=pid)return false;
        ++matches;
    }
    return matches==1&&worker.pid()==pid&&worker.live_identity();
}
// After a client connects, verify its exact server-side established socket
// before sending *any* sensitive bytes. Listener-only proof has a bind/connect
// race. The connection must remain open and ownership checked after response.
inline bool owns_loopback_connection(const OwnedCoreWorker &worker,unsigned server_port,unsigned client_port) {
    if(server_port==0||client_port==0||server_port>65535||client_port>65535||server_port==client_port||!worker.live_identity())return false;
    const DWORD pid=worker.pid();
    std::vector<MIB_TCPROW_OWNER_PID> rows;
    if(!read_tcp_owner_table(TCP_TABLE_OWNER_PID_ALL,rows))return false;
    unsigned matches=0;
    for(const auto &row:rows){
        if(port_number(row.dwLocalPort)!=server_port||port_number(row.dwRemotePort)!=client_port)continue;
        if(!exact_ipv4_loopback(row.dwLocalAddr)||!exact_ipv4_loopback(row.dwRemoteAddr)||row.dwState!=MIB_TCP_STATE_ESTAB||row.dwOwningPid!=pid)return false;
        ++matches;
    }
    return matches==1&&worker.pid()==pid&&worker.live_identity();
}
}
#endif
#endif
