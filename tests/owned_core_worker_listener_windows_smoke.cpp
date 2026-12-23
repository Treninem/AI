#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_worker_listener_windows.h"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
using namespace trenvoq_core_worker;
struct Wsa {bool ok=false;Wsa(){WSADATA data{};ok=WSAStartup(MAKEWORD(2,2),&data)==0;}~Wsa(){if(ok)WSACleanup();}};
struct Socket {SOCKET s=INVALID_SOCKET;Socket()=default;explicit Socket(SOCKET value):s(value){}~Socket(){if(s!=INVALID_SOCKET)closesocket(s);}Socket(const Socket&)=delete;Socket& operator=(const Socket&)=delete;bool valid()const{return s!=INVALID_SOCKET;}};
static bool listen_dynamic(Socket &sock,unsigned &port,bool loopback=true){
    sock.s=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);if(!sock.valid())return false;
    BOOL exclusive=TRUE;if(setsockopt(sock.s,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<const char*>(&exclusive),sizeof(exclusive))!=0)return false;
    sockaddr_in local{};local.sin_family=AF_INET;local.sin_addr.s_addr=htonl(loopback?INADDR_LOOPBACK:INADDR_ANY);local.sin_port=0;
    if(bind(sock.s,reinterpret_cast<sockaddr*>(&local),sizeof(local))!=0||listen(sock.s,1)!=0)return false;
    int len=sizeof(local);if(getsockname(sock.s,reinterpret_cast<sockaddr*>(&local),&len)!=0)return false;
    port=ntohs(local.sin_port);return port>0;
}
static bool still_listening(SOCKET sock,unsigned expected){
    BOOL accepting=FALSE;int len=sizeof(accepting);
    if(getsockopt(sock,SOL_SOCKET,SO_ACCEPTCONN,reinterpret_cast<char*>(&accepting),&len)!=0||!accepting)return false;
    sockaddr_in local{};len=sizeof(local);
    return getsockname(sock,reinterpret_cast<sockaddr*>(&local),&len)==0&&ntohs(local.sin_port)==expected;
}
static bool timeout_io(SOCKET sock){DWORD ms=4000;return setsockopt(sock,SOL_SOCKET,SO_RCVTIMEO,reinterpret_cast<const char*>(&ms),sizeof(ms))==0&&setsockopt(sock,SOL_SOCKET,SO_SNDTIMEO,reinterpret_cast<const char*>(&ms),sizeof(ms))==0;}
static bool send_all(SOCKET sock,const std::string &value){size_t pos=0;while(pos<value.size()){const auto n=send(sock,value.data()+pos,static_cast<int>(value.size()-pos),0);if(n<=0)return false;pos+=static_cast<size_t>(n);}return true;}
static bool read_header(SOCKET sock,std::string &out){char buffer[512];out.clear();while(out.size()<4096){const auto n=recv(sock,buffer,sizeof(buffer),0);if(n<=0)return false;out.append(buffer,static_cast<size_t>(n));if(out.find("\r\n\r\n")!=std::string::npos)return true;}return false;}
static int child(const wchar_t *report){
    Wsa w;if(!w.ok)return 20;Socket listener;unsigned port=0;if(!listen_dynamic(listener,port))return 21;
    // Disposable fixture port report only. Child binds port0 itself: no
    // parent release/rebind timing race, no inherited handles or user files.
    {std::ofstream f{std::filesystem::path(report)};f<<port<<"\n";if(!f)return 22;}
    fd_set readers;FD_ZERO(&readers);FD_SET(listener.s,&readers);timeval limit{15,0};
    if(select(0,&readers,nullptr,nullptr,&limit)!=1)return 23;
    Socket connection(accept(listener.s,nullptr,nullptr));if(!connection.valid()||!timeout_io(connection.s))return 24;
    std::string request;if(!read_header(connection.s,request)||request.rfind("GET /health HTTP/1.1\r\n",0)!=0)return 25;
    if(!send_all(connection.s,"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: keep-alive\r\n\r\nOK"))return 26;
    // Keep the connection established so the parent can recheck ownership
    // after receiving the response. Parent explicitly retires this child.
    Sleep(15000);return 0;
}
int wmain(int argc,wchar_t **argv){
    if(argc==3&&std::wstring(argv[1])==L"--fixture-listener-child")return child(argv[2]);
    Wsa w;if(!w.ok)return 1;
    wchar_t exe[32768]{};DWORD n=GetModuleFileNameW(nullptr,exe,32768);if(n==0||n>=32768)return 2;
    wchar_t temp[MAX_PATH]{};DWORD len=GetTempPathW(MAX_PATH,temp);if(len==0||len>=MAX_PATH)return 3;
    wchar_t report[MAX_PATH]{};if(!GetTempFileNameW(temp,L"tqw",0,report))return 4;
    struct ReportCleanup{const wchar_t *p;~ReportCleanup(){DeleteFileW(p);}} cleanup{report};
    Socket foreign,wild;unsigned foreign_port=0,wild_port=0;
    if(!listen_dynamic(foreign,foreign_port)||!listen_dynamic(wild,wild_port,false))return 5;
    OwnedCoreWorker worker;if(!worker.launch(exe,{L"--fixture-listener-child",report})||!worker.live_identity())return 6;
    unsigned port=0;
    const ULONGLONG until=GetTickCount64()+6000;
    while(GetTickCount64()<until){std::ifstream f{std::filesystem::path(report)};unsigned candidate=0;if(f>>candidate&&candidate>0&&candidate<=65535){port=candidate;if(owns_loopback_listener(worker,port))break;}Sleep(20);}
    if(port==0||!owns_loopback_listener(worker,port))return 7;
    if(owns_loopback_listener(worker,foreign_port)||owns_loopback_listener(worker,wild_port)||owns_loopback_listener(worker,0))return 8;
    Socket client(socket(AF_INET,SOCK_STREAM,IPPROTO_TCP));if(!client.valid()||!timeout_io(client.s))return 9;
    sockaddr_in remote{};remote.sin_family=AF_INET;remote.sin_addr.s_addr=htonl(INADDR_LOOPBACK);remote.sin_port=htons(static_cast<u_short>(port));
    if(connect(client.s,reinterpret_cast<sockaddr*>(&remote),sizeof(remote))!=0)return 10;
    sockaddr_in local{};int local_len=sizeof(local);if(getsockname(client.s,reinterpret_cast<sockaddr*>(&local),&local_len)!=0)return 11;
    const unsigned client_port=ntohs(local.sin_port);
    const ULONGLONG visible=GetTickCount64()+2000;while(!owns_loopback_connection(worker,port,client_port)&&GetTickCount64()<visible)Sleep(10);
    if(!owns_loopback_connection(worker,port,client_port)||owns_loopback_connection(worker,foreign_port,client_port))return 12;
    if(!send_all(client.s,"GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\n\r\n"))return 13;
    std::string response;if(!read_header(client.s,response)||response.rfind("HTTP/1.1 200 OK\r\n",0)!=0)return 14;
    // Header/body may arrive in different TCP segments; consume exact body.
    const size_t body=response.find("\r\n\r\n")+4;
    while(response.size()-body<2){char buf[2];const auto nread=recv(client.s,buf,sizeof(buf),0);if(nread<=0)return 15;response.append(buf,static_cast<size_t>(nread));}
    if(response.substr(body)!="OK"||!owns_loopback_listener(worker,port)||!owns_loopback_connection(worker,port,client_port))return 16;
    if(worker.retire(4000)!=OwnedCoreWorker::Retire::retired||owns_loopback_listener(worker,port)||owns_loopback_connection(worker,port,client_port))return 17;
    // Both unrelated listeners remain owned by this test process and usable.
    if(!still_listening(foreign.s,foreign_port)||!still_listening(wild.s,wild_port))return 18;
    std::cout<<"OWNED_CORE_LISTENER_WINDOWS_PASS exact_listener=true foreign_rejected=true wildcard_rejected=true connection_tuple=true health_before_after=true stale_rejected=true unrelated_survives=true\n";
}
