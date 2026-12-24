#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_http_windows.h"
#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_worker_launch_contract.h"
#include <bcrypt.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#ifdef _MSC_VER
#pragma comment(lib,"bcrypt.lib")
#endif
using namespace trenvoq_core_worker;
struct Wsa {bool ok=false;Wsa(){WSADATA d{};ok=WSAStartup(MAKEWORD(2,2),&d)==0;}~Wsa(){if(ok)WSACleanup();}};
struct Socket {SOCKET s=INVALID_SOCKET;~Socket(){if(s!=INVALID_SOCKET)closesocket(s);}Socket()=default;Socket(const Socket&)=delete;Socket& operator=(const Socket&)=delete;};
static bool key_random(std::string &key){unsigned char raw[32]{};if(BCryptGenRandom(nullptr,raw,sizeof(raw),BCRYPT_USE_SYSTEM_PREFERRED_RNG)!=0)return false;constexpr char hex[]="0123456789abcdef";key.clear();for(auto x:raw){key.push_back(hex[x>>4]);key.push_back(hex[x&15]);}SecureZeroMemory(raw,sizeof(raw));return true;}
static void wipe(std::string &s){if(!s.empty())SecureZeroMemory(s.data(),s.size());s.clear();}
static bool reserve(Socket &s,unsigned &port){s.s=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);if(s.s==INVALID_SOCKET)return false;BOOL ex=TRUE;if(setsockopt(s.s,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<const char*>(&ex),sizeof(ex))!=0)return false;sockaddr_in a{};a.sin_family=AF_INET;a.sin_addr.s_addr=htonl(INADDR_LOOPBACK);a.sin_port=0;if(bind(s.s,reinterpret_cast<sockaddr*>(&a),sizeof(a))!=0)return false;int n=sizeof(a);if(getsockname(s.s,reinterpret_cast<sockaddr*>(&a),&n)!=0)return false;port=ntohs(a.sin_port);return port>0;}
struct Result {bool complete=false,canceled=false;OwnedCoreHttpPump::Failure failure=OwnedCoreHttpPump::Failure::none;std::string body;ULONGLONG elapsed=0,first_content=0;};
// Only synthetic fixture proof detection; Python verifier strictly parses
// actual SSE event JSON afterward. Never substitute/generate answers here.
static bool visible_delta(const std::string &s){size_t at=0;while((at=s.find("\"content\"",at))!=std::string::npos){at+=9;while(at<s.size()&&(s[at]==' '||s[at]=='\t'))++at;if(at>=s.size()||s[at++]!=':')continue;while(at<s.size()&&(s[at]==' '||s[at]=='\t'))++at;if(at+1<s.size()&&s[at]=='"'&&s[at+1]!='"')return true;}return false;}
static Result request(const OwnedCoreWorker &worker,unsigned port,const std::string &key,CoreEndpoint endpoint,const std::string &json,OwnedCoreHttpPump::Limits limits,bool stop_at_content=false){
 Result result;OwnedCoreHttpPump pump(worker,port,limits);const ULONGLONG start=GetTickCount64();if(!pump.start(endpoint,key,json)){result.failure=pump.failure();return result;}
 std::string chunk;while(pump.state()!=OwnedCoreHttpPump::State::complete&&pump.state()!=OwnedCoreHttpPump::State::failed&&pump.state()!=OwnedCoreHttpPump::State::cancelled){pump.poll(chunk);result.body+=chunk;if(result.first_content==0&&visible_delta(result.body))result.first_content=GetTickCount64()-start+1;
  if(stop_at_content&&result.first_content>0&&pump.state()!=OwnedCoreHttpPump::State::complete&&result.body.find("data: [DONE]")==std::string::npos){pump.cancel();break;}
  Sleep(2);
 }
 result.elapsed=GetTickCount64()-start;result.complete=pump.state()==OwnedCoreHttpPump::State::complete;result.canceled=pump.state()==OwnedCoreHttpPump::State::cancelled;result.failure=pump.failure();return result;
}
static bool save(const std::filesystem::path &directory,const wchar_t *name,const std::string &value){std::ofstream f(directory/name,std::ios::binary);f.write(value.data(),static_cast<std::streamsize>(value.size()));return bool(f);}
static bool slot_idle(const std::string &raw){std::string compact;for(char c:raw)if(c!=' '&&c!='\t'&&c!='\r'&&c!='\n')compact.push_back(c);const auto first=compact.find("\"is_processing\":false");return first!=std::string::npos&&compact.find("\"is_processing\":",first+1)==std::string::npos&&compact.find("\"is_processing\":true")==std::string::npos;}
struct Engine {Handle model_pin;OwnedCoreWorker worker;unsigned port=0;std::string key;~Engine(){wipe(key);} };
static bool start_engine(Engine &engine,const std::wstring &exe,const std::wstring &model,const std::filesystem::path &evidence,const wchar_t *health_name){
 if(engine.worker.retire(0)!=OwnedCoreWorker::Retire::retired)return false;
 engine.model_pin=pin_image(model);ImageIdentity model_id{};if(!engine.model_pin.valid()||!image_identity(engine.model_pin.get(),model_id))return false;
 Socket reserved;unsigned port=0;if(!reserve(reserved,port)||!key_random(engine.key))return false;
 std::vector<std::wstring> args;if(!fixed_llama_argv(model_id.canonical,port,true,args))return false;
 args.push_back(L"--api-key");args.emplace_back(engine.key.begin(),engine.key.end());
 if(closesocket(reserved.s)!=0)return false;
 reserved.s=INVALID_SOCKET;
 const ULONGLONG started=GetTickCount64();if(!engine.worker.launch(exe,args))return false;engine.port=port;
 const ULONGLONG until=started+120000;OwnedCoreHttpPump::Limits health;health.connect_ms=1000;health.transport_idle_ms=1500;health.total_ms=2500;health.response_bytes=8192;
 OwnedCoreHttpPump::Failure last_failure=OwnedCoreHttpPump::Failure::none;
 while(GetTickCount64()<until&&engine.worker.live_identity()){
  if(owns_loopback_listener(engine.worker,engine.port)){
   auto response=request(engine.worker,engine.port,engine.key,CoreEndpoint::health,"",health);
   last_failure=response.failure;
   if(response.complete){if(!save(evidence,health_name,response.body))return false;std::cout<<"NATIVE_REAL_HEALTH_OK cold_ms="<<GetTickCount64()-started<<" listener_owned=true\n";return true;}
  }
  Sleep(100);
 }
 std::cout<<"NATIVE_REAL_HEALTH_FAILED failure="<<static_cast<int>(last_failure)<<" owned="<<engine.worker.live_identity()<<"\n";
 return false;
}
int wmain(int argc,wchar_t **argv){
 // Test-only paths passed by hosted runner after exact signed/official
 // asset verification; not a product script/native launch API.
 if(argc!=4)return 1;Wsa w;if(!w.ok)return 2;
 const std::wstring exe=argv[1],model=argv[2];const std::filesystem::path evidence(argv[3]);if(!std::filesystem::is_directory(evidence))return 3;
 Engine engine;if(!start_engine(engine,exe,model,evidence,L"health.json"))return 4;
 OwnedCoreHttpPump::Limits generation;generation.connect_ms=3000;generation.transport_idle_ms=90000;generation.total_ms=120000;generation.response_bytes=2u*1024u*1024u;
 const std::string first=R"({"model":"AuroraFox-Core","messages":[{"role":"system","content":"Reply briefly in English."},{"role":"user","content":"Reply with exactly the word READY."}],"temperature":0.0,"max_tokens":32,"stream":true,"return_progress":true,"reasoning_effort":"none"})";
 const std::string long_prompt=R"({"model":"AuroraFox-Core","messages":[{"role":"system","content":"Provide the requested text only."},{"role":"user","content":"Write a numbered list of forty ordinary household objects, each with a short description."}],"temperature":0.0,"max_tokens":256,"stream":true,"return_progress":true,"reasoning_effort":"none"})";
 const std::string final=R"({"model":"AuroraFox-Core","messages":[{"role":"system","content":"Reply briefly in English."},{"role":"user","content":"Reply with exactly the word NEXT."}],"temperature":0.0,"max_tokens":32,"stream":true,"return_progress":true,"reasoning_effort":"none"})";
 auto chat=request(engine.worker,engine.port,engine.key,CoreEndpoint::chat,first,generation);if(!save(evidence,L"chat.sse",chat.body)||!chat.complete||chat.first_content==0){std::cout<<"NATIVE_REAL_CHAT_FAILED failure="<<static_cast<int>(chat.failure)<<" bytes="<<chat.body.size()<<"\n";return 5;}
 std::cout<<"NATIVE_REAL_CHAT_OK first_ms="<<chat.first_content<<" total_ms="<<chat.elapsed<<"\n";
 auto stop=request(engine.worker,engine.port,engine.key,CoreEndpoint::chat,long_prompt,generation,true);if(!save(evidence,L"stop.sse",stop.body)||!stop.canceled||stop.first_content==0||!engine.worker.live_identity()){std::cout<<"NATIVE_REAL_STOP_FAILED failure="<<static_cast<int>(stop.failure)<<" bytes="<<stop.body.size()<<" complete="<<stop.complete<<"\n";return 6;}
 std::cout<<"NATIVE_REAL_STOP_OK first_ms="<<stop.first_content<<" elapsed_ms="<<stop.elapsed<<" no_replay=true\n";
 bool released=false;const ULONGLONG recovery=GetTickCount64();OwnedCoreHttpPump::Limits slots;slots.connect_ms=400;slots.transport_idle_ms=400;slots.total_ms=600;slots.response_bytes=65536;
 while(GetTickCount64()-recovery<1600&&engine.worker.live_identity()){
  auto status=request(engine.worker,engine.port,engine.key,CoreEndpoint::slots,"",slots);
  if(status.complete&&slot_idle(status.body)){released=save(evidence,L"slots.json",status.body);break;}Sleep(80);
 }
 if(released)std::cout<<"NATIVE_REAL_RECOVERY released=true restart=false ms="<<GetTickCount64()-recovery<<"\n";
 else {
  if(engine.worker.retire(4000)!=OwnedCoreWorker::Retire::retired||engine.worker.live_or_retiring())return 7;
  wipe(engine.key);
  if(!start_engine(engine,exe,model,evidence,L"restart-health.json"))return 8;
  std::cout<<"NATIVE_REAL_RECOVERY released=false restart=true prior_exit=true no_replay=true ms="<<GetTickCount64()-recovery<<"\n";
 }
 auto next=request(engine.worker,engine.port,engine.key,CoreEndpoint::chat,final,generation);if(!save(evidence,L"next.sse",next.body)||!next.complete||next.first_content==0){std::cout<<"NATIVE_REAL_NEXT_FAILED failure="<<static_cast<int>(next.failure)<<" bytes="<<next.body.size()<<"\n";return 9;}
 std::cout<<"NATIVE_REAL_NEXT_OK first_ms="<<next.first_content<<" total_ms="<<next.elapsed<<"\n";
 if(engine.worker.retire(4000)!=OwnedCoreWorker::Retire::retired||engine.worker.live_or_retiring())return 10;
 std::cout<<"NATIVE_REAL_PINNED_TRANSPORT_PASS authenticated_same_tuple=true actual_model=true sse=true stop_next=true owned_retired=true no_managed_provider_grant=true\n";
}
