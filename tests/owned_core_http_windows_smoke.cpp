#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_http_windows.h"
#include <filesystem>
#include <fstream>
#include <iostream>
using namespace trenvoq_core_worker;
struct Wsa {bool ok=false;Wsa(){WSADATA data{};ok=WSAStartup(MAKEWORD(2,2),&data)==0;}~Wsa(){if(ok)WSACleanup();}};
struct Socket {SOCKET s=INVALID_SOCKET;Socket()=default;explicit Socket(SOCKET value):s(value){}~Socket(){if(s!=INVALID_SOCKET)closesocket(s);}Socket(const Socket&)=delete;Socket& operator=(const Socket&)=delete;bool valid()const{return s!=INVALID_SOCKET;}};
static const std::string fixture_key(64,'a');
static const std::string fixture_body="{\"synthetic\":true}";
static bool listen_dynamic(Socket &sock,unsigned &port){sock.s=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);if(!sock.valid())return false;BOOL exclusive=TRUE;if(setsockopt(sock.s,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<const char*>(&exclusive),sizeof(exclusive))!=0)return false;sockaddr_in local{};local.sin_family=AF_INET;local.sin_addr.s_addr=htonl(INADDR_LOOPBACK);local.sin_port=0;if(bind(sock.s,reinterpret_cast<sockaddr*>(&local),sizeof(local))!=0||listen(sock.s,1)!=0)return false;int len=sizeof(local);if(getsockname(sock.s,reinterpret_cast<sockaddr*>(&local),&len)!=0)return false;port=ntohs(local.sin_port);return port>0;}
static bool timeout_io(SOCKET sock){DWORD ms=4000;return setsockopt(sock,SOL_SOCKET,SO_RCVTIMEO,reinterpret_cast<const char*>(&ms),sizeof(ms))==0&&setsockopt(sock,SOL_SOCKET,SO_SNDTIMEO,reinterpret_cast<const char*>(&ms),sizeof(ms))==0;}
static bool send_all(SOCKET sock,const std::string &value){size_t pos=0;while(pos<value.size()){const auto n=send(sock,value.data()+pos,static_cast<int>(value.size()-pos),0);if(n<=0)return false;pos+=static_cast<size_t>(n);}return true;}
static bool receive_exact(SOCKET sock,const std::string &expected){std::string value;char buf[512];while(value.size()<expected.size()){const int n=recv(sock,buf,static_cast<int>(std::min<size_t>(sizeof(buf),expected.size()-value.size())),0);if(n<=0)return false;value.append(buf,static_cast<size_t>(n));}return value==expected;}
static bool receive_close(SOCKET sock){char value=0;const int n=recv(sock,&value,1,0);return n==0||(n==SOCKET_ERROR&&WSAGetLastError()==WSAECONNRESET);}
static bool accept_ready(SOCKET sock){fd_set readers;FD_ZERO(&readers);FD_SET(sock,&readers);timeval limit{10,0};return select(0,&readers,nullptr,nullptr,&limit)==1;}
static int child(const wchar_t *report){
 Wsa w;if(!w.ok)return 20;Socket listener;unsigned port=0;if(!listen_dynamic(listener,port))return 21;
 {std::ofstream f{std::filesystem::path(report)};f<<port<<"\n";if(!f)return 22;}
 for(int i=0;i<3;++i){
  if(!accept_ready(listener.s))return 23;
  Socket connection(accept(listener.s,nullptr,nullptr));if(!connection.valid()||!timeout_io(connection.s))return 24;
  const CoreEndpoint endpoint=i==0?CoreEndpoint::health:(i==1?CoreEndpoint::chat:CoreEndpoint::tokenize);
  std::string expected;if(!fixed_core_request(endpoint,port,fixture_key,i==0?"":fixture_body,expected)||!receive_exact(connection.s,expected))return 25;
  if(i==0){
   if(!send_all(connection.s,"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: keep-alive\r\n\r\n2\r\nO"))return 26;
   Sleep(40);if(!send_all(connection.s,"K\r\n0\r\n\r\n"))return 27;
  }else if(i==1){
   if(!send_all(connection.s,"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Type: text/event-stream\r\nConnection: keep-alive\r\n\r\n3\r\nSSE\r\n"))return 28;
  }
  // Third request intentionally stalls. All three wait for client's own
  // close, no process termination or retry. Harmless synthetic bytes only.
  if(!receive_close(connection.s))return 29;
 }
 Sleep(10000);return 0;
}
int wmain(int argc,wchar_t **argv){
 if(argc==3&&std::wstring(argv[1])==L"--fixture-http-child")return child(argv[2]);
 Wsa w;if(!w.ok)return 1;wchar_t exe[32768]{};DWORD n=GetModuleFileNameW(nullptr,exe,32768);if(n==0||n>=32768)return 2;
 wchar_t temp[MAX_PATH]{};DWORD len=GetTempPathW(MAX_PATH,temp);if(len==0||len>=MAX_PATH)return 3;wchar_t report[MAX_PATH]{};if(!GetTempFileNameW(temp,L"tqh",0,report))return 4;
 struct Cleanup{const wchar_t *p;~Cleanup(){DeleteFileW(p);}} cleanup{report};
 Socket foreign;unsigned foreign_port=0;if(!listen_dynamic(foreign,foreign_port))return 5;
 OwnedCoreWorker worker;if(!worker.launch(exe,{L"--fixture-http-child",report})||!worker.live_identity())return 6;
 unsigned port=0;const ULONGLONG until=GetTickCount64()+6000;
 while(GetTickCount64()<until){std::ifstream f{std::filesystem::path(report)};unsigned candidate=0;if(f>>candidate&&candidate>0&&candidate<=65535){port=candidate;if(owns_loopback_listener(worker,port))break;}Sleep(20);}
 if(port==0||!owns_loopback_listener(worker,port))return 7;
 OwnedCoreHttpPump::Limits limits;limits.connect_ms=2000;limits.transport_idle_ms=3000;limits.total_ms=8000;limits.response_bytes=1024;
 OwnedCoreHttpPump wrong(worker,foreign_port,limits);
 if(wrong.start(CoreEndpoint::chat,fixture_key,fixture_body)||wrong.state()!=OwnedCoreHttpPump::State::failed||wrong.failure()!=OwnedCoreHttpPump::Failure::identity)return 8;
 fd_set reads;FD_ZERO(&reads);FD_SET(foreign.s,&reads);timeval zero{};if(select(0,&reads,nullptr,nullptr,&zero)!=0)return 9;
 OwnedCoreHttpPump good(worker,port,limits);if(!good.start(CoreEndpoint::health,fixture_key,""))return 10;
 std::string output,chunk;const ULONGLONG done=GetTickCount64()+9000;
 while(good.state()!=OwnedCoreHttpPump::State::complete&&good.state()!=OwnedCoreHttpPump::State::failed&&GetTickCount64()<done){good.poll(chunk);output+=chunk;Sleep(2);}
 if(good.state()!=OwnedCoreHttpPump::State::complete||output!="OK"||!worker.live_identity())return 11;
 OwnedCoreHttpPump canceled(worker,port,limits);if(!canceled.start(CoreEndpoint::chat,fixture_key,fixture_body))return 12;
 output.clear();const ULONGLONG canceluntil=GetTickCount64()+8000;
 while(output.empty()&&canceled.state()!=OwnedCoreHttpPump::State::failed&&GetTickCount64()<canceluntil){canceled.poll(chunk);output+=chunk;Sleep(2);}
 if(output!="SSE"||canceled.cancel()!=OwnedCoreHttpPump::State::cancelled||canceled.poll(chunk)!=OwnedCoreHttpPump::State::cancelled||!chunk.empty()||!worker.live_identity())return 13;
 auto short_limits=limits;short_limits.transport_idle_ms=1200;short_limits.total_ms=6000;
 OwnedCoreHttpPump stalled(worker,port,short_limits);if(!stalled.start(CoreEndpoint::tokenize,fixture_key,fixture_body))return 14;
 const ULONGLONG stalluntil=GetTickCount64()+7000;output.clear();bool sent_request=false;
 while(stalled.state()!=OwnedCoreHttpPump::State::failed&&stalled.state()!=OwnedCoreHttpPump::State::complete&&GetTickCount64()<stalluntil){stalled.poll(chunk);sent_request=sent_request||stalled.state()==OwnedCoreHttpPump::State::reading;output+=chunk;Sleep(2);}
 if(!sent_request||stalled.state()!=OwnedCoreHttpPump::State::failed||stalled.failure()!=OwnedCoreHttpPump::Failure::transport_idle||!output.empty()||!worker.live_identity())return 15;
 if(worker.retire(4000)!=OwnedCoreWorker::Retire::retired)return 16;
 OwnedCoreHttpPump stale(worker,port,limits);if(stale.start(CoreEndpoint::health,fixture_key,"")||stale.state()!=OwnedCoreHttpPump::State::failed||stale.failure()!=OwnedCoreHttpPump::Failure::identity)return 17;
 BOOL accepting=FALSE;int acceptlen=sizeof(accepting);if(getsockopt(foreign.s,SOL_SOCKET,SO_ACCEPTCONN,reinterpret_cast<char*>(&accepting),&acceptlen)!=0||!accepting)return 18;
 std::cout<<"OWNED_CORE_HTTP_WINDOWS_PASS same_tuple_before_after=true authenticated_fixed_request=true foreign_no_connect=true chunked_fragmented=true targeted_cancel=true idle_timeout=true stale_refused=true owned_worker_survived_cancel=true no_model=true\n";
}
