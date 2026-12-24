#ifndef TRENVOQ_OWNED_CORE_HTTP_WINDOWS_H
#define TRENVOQ_OWNED_CORE_HTTP_WINDOWS_H
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "owned_core_worker_listener_windows.h"
#include "owned_core_http_contract.h"
namespace trenvoq_core_worker {
// Internal nonblocking single request. No arbitrary URL, socket handle,
// authentication key or worker PID exposed. Owner must outlive this pump.
// A future GDScript adapter feeds decoded chunks into its existing semantic
// SSE progress parser; transport idle bytes are NOT proof of token progress.
class OwnedCoreHttpPump final {
public:
    enum class State { initial,connecting,sending,reading,complete,cancelled,failed };
    enum class Failure { none,invalid_request,identity,connect_timeout,transport_idle,total_budget,transport,protocol };
    struct Limits {DWORD connect_ms=3000;DWORD transport_idle_ms=15000;DWORD total_ms=90000;size_t response_bytes=1024u*1024u;};
private:
    const OwnedCoreWorker &worker_;
    const unsigned server_port_;
    const Limits limits_;
    CoreHttpBodyDecoder decoder_;
    SOCKET sock_=INVALID_SOCKET;
    State state_=State::initial;
    Failure failure_=Failure::none;
    std::string request_;
    size_t sent_=0;
    unsigned client_port_=0;
    ULONGLONG since_=0,last_io_=0;
    bool first_response_proven_=false;
    void forget_request(){if(!request_.empty())SecureZeroMemory(request_.data(),request_.size());request_.clear();}
    void close_socket(){if(sock_!=INVALID_SOCKET){closesocket(sock_);sock_=INVALID_SOCKET;}forget_request();}
    State fail(Failure why){close_socket();failure_=why;state_=State::failed;return state_;}
    bool tuple_owned()const{return client_port_>0&&owns_loopback_connection(worker_,server_port_,client_port_);}
    bool ready_to_write()const{
        fd_set writes,errors;FD_ZERO(&writes);FD_ZERO(&errors);FD_SET(sock_,&writes);FD_SET(sock_,&errors);timeval zero{};
        int result=select(0,nullptr,&writes,&errors,&zero);return result>0&&(FD_ISSET(sock_,&writes)||FD_ISSET(sock_,&errors));
    }
    bool valid_limits()const{return limits_.connect_ms>0&&limits_.connect_ms<=3000&&limits_.transport_idle_ms>0&&limits_.transport_idle_ms<=90000&&limits_.total_ms>=limits_.connect_ms&&limits_.total_ms<=180000&&!decoder_.bad();}
public:
    OwnedCoreHttpPump(const OwnedCoreWorker &worker,unsigned port,const Limits &limits):worker_(worker),server_port_(port),limits_(limits),decoder_(limits.response_bytes){}
    OwnedCoreHttpPump(const OwnedCoreHttpPump&)=delete;
    OwnedCoreHttpPump& operator=(const OwnedCoreHttpPump&)=delete;
    ~OwnedCoreHttpPump(){close_socket();}
    State state()const{return state_;}
    Failure failure()const{return failure_;}
    bool start(CoreEndpoint endpoint,std::string_view key,std::string_view body){
        if(state_!=State::initial)return false;
        if(!valid_limits()||!fixed_core_request(endpoint,server_port_,key,body,request_)){fail(Failure::invalid_request);return false;}
        if(!owns_loopback_listener(worker_,server_port_)){fail(Failure::identity);return false;}
        sock_=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);if(sock_==INVALID_SOCKET){fail(Failure::transport);return false;}
        u_long nonblocking=1;if(ioctlsocket(sock_,FIONBIO,&nonblocking)!=0){fail(Failure::transport);return false;}
        sockaddr_in remote{};remote.sin_family=AF_INET;remote.sin_addr.s_addr=htonl(INADDR_LOOPBACK);remote.sin_port=htons(static_cast<u_short>(server_port_));
        since_=last_io_=GetTickCount64();state_=State::connecting;
        if(connect(sock_,reinterpret_cast<sockaddr*>(&remote),sizeof(remote))!=0){const int err=WSAGetLastError();if(err!=WSAEWOULDBLOCK&&err!=WSAEINPROGRESS&&err!=WSAEALREADY){fail(Failure::transport);return false;}}
        return true;
    }
    State cancel(){
        if(state_!=State::complete&&state_!=State::failed){close_socket();state_=State::cancelled;}
        return state_;
    }
    State poll(std::string &decoded){
        decoded.clear();
        if(state_==State::initial||state_==State::complete||state_==State::cancelled||state_==State::failed)return state_;
        const ULONGLONG now=GetTickCount64();
        if(now-since_>=limits_.total_ms)return fail(Failure::total_budget);
        if(now-last_io_>=limits_.transport_idle_ms)return fail(Failure::transport_idle);
        if(state_==State::connecting){
            if(now-since_>=limits_.connect_ms)return fail(Failure::connect_timeout);
            if(!worker_.live_identity())return fail(Failure::identity);
            if(!ready_to_write())return state_;
            int error=0,len=sizeof(error);if(getsockopt(sock_,SOL_SOCKET,SO_ERROR,reinterpret_cast<char*>(&error),&len)!=0||error!=0)return fail(Failure::transport);
            sockaddr_in local{};len=sizeof(local);
            if(getsockname(sock_,reinterpret_cast<sockaddr*>(&local),&len)!=0||local.sin_family!=AF_INET||!exact_ipv4_loopback(local.sin_addr.s_addr))return fail(Failure::transport);
            client_port_=ntohs(local.sin_port);
            // TCP table can lag establishment. Wait boundedly, and never
            // send any request/key/body to a socket without exact proof.
            if(!tuple_owned())return state_;
            state_=State::sending;last_io_=now;
        }
        if(state_==State::sending){
            if(!worker_.live_identity())return fail(Failure::identity);
            if(sent_==0&&!tuple_owned())return fail(Failure::identity);
            const size_t count=std::min<size_t>(16u*1024u,request_.size()-sent_);
            const int n=send(sock_,request_.data()+sent_,static_cast<int>(count),0);
            if(n==SOCKET_ERROR){if(WSAGetLastError()==WSAEWOULDBLOCK)return state_;return fail(Failure::transport);}
            if(n<=0)return fail(Failure::transport);
            sent_+=static_cast<size_t>(n);last_io_=GetTickCount64();
            if(sent_!=request_.size())return state_;
            // Same connected tuple after all request bytes, not a second connection.
            if(!tuple_owned())return fail(Failure::identity);
            forget_request();state_=State::reading;
        }
        if(state_==State::reading){
            if(!worker_.live_identity())return fail(Failure::identity);
            char buffer[16*1024];const int n=recv(sock_,buffer,sizeof(buffer),0);
            if(n==SOCKET_ERROR){if(WSAGetLastError()==WSAEWOULDBLOCK)return state_;return fail(Failure::transport);}
            if(n<=0)return fail(Failure::protocol); // EOF before complete framed response is truncated
            if(!first_response_proven_){if(!tuple_owned())return fail(Failure::identity);first_response_proven_=true;}
            if(!decoder_.feed(std::string_view(buffer,static_cast<size_t>(n)),decoded))return fail(Failure::protocol);
            last_io_=GetTickCount64();
            if(decoder_.done()){
                // Experimental strict keep-alive proof. If backend closes
                // early or identity lost, discard this terminal chunk.
                if(!tuple_owned()){decoded.clear();return fail(Failure::identity);}
                close_socket();state_=State::complete;
            }
        }
        return state_;
    }
};
}
#endif
#endif
