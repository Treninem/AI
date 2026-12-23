#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_worker_experimental_gate.h"
#include <filesystem>
#include <fstream>
#include <iostream>
using namespace trenvoq_core_worker;
static int child(int argc,wchar_t **argv){
 // This harmless fixture accepts only the native wrapper's known fixed
 // llama-shaped argv. It never loads a model, serves prompts or logs key.
 if(argc!=26)return 20;
 std::vector<std::wstring> args;for(int i=1;i<argc;++i)args.emplace_back(argv[i]);
 if(args[0]!=L"-m"||args[2]!=L"--host"||args[3]!=L"127.0.0.1"||args[4]!=L"--port"||args[21]!=L"--cache-ram"||args[22]!=L"0"||args[23]!=L"--api-key")return 21;
 const auto &key=args[24];if(key.size()!=64||key.find_first_not_of(L"0123456789abcdef")!=std::wstring::npos)return 22;
 unsigned port=0;try{port=static_cast<unsigned>(std::stoul(args[5]));}catch(...){return 23;}
 if(port==0||port>65535)return 23;
 WSADATA wsa{};if(WSAStartup(MAKEWORD(2,2),&wsa)!=0)return 24;
 SOCKET listener=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);if(listener==INVALID_SOCKET){WSACleanup();return 25;}
 BOOL exclusive=TRUE;sockaddr_in local{};local.sin_family=AF_INET;local.sin_addr.s_addr=htonl(INADDR_LOOPBACK);local.sin_port=htons(static_cast<u_short>(port));
 if(setsockopt(listener,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<const char*>(&exclusive),sizeof(exclusive))!=0||bind(listener,reinterpret_cast<sockaddr*>(&local),sizeof(local))!=0||listen(listener,1)!=0){closesocket(listener);WSACleanup();return 26;}
 Sleep(18000);closesocket(listener);WSACleanup();return 0;
}
int wmain(int argc,wchar_t **argv){
 if(argc>1)return child(argc,argv);
 {
  ExperimentalCoreWorkerGate gate;
  if(!gate.available()||gate.active()||gate.poll()!=ExperimentalCoreWorkerGate::State::inactive)return 1;
  if(gate.start_signed_default(L"Z:\\invalid-no-such-fixture.exe",L"Z:\\invalid-no-such-fixture.gguf"))return 2;
  if(gate.active()||gate.retire()!=ExperimentalCoreWorkerGate::State::inactive)return 3;
 }
 wchar_t exe[32768]{};DWORD n=GetModuleFileNameW(nullptr,exe,32768);if(n==0||n>=32768)return 4;
 wchar_t temp[MAX_PATH]{};DWORD len=GetTempPathW(MAX_PATH,temp);if(len==0||len>=MAX_PATH)return 5;
 wchar_t name[MAX_PATH]{};if(!GetTempFileNameW(temp,L"tqg",0,name))return 6;
 std::wstring model(name);model+=L".gguf";
 if(!MoveFileExW(name,model.c_str(),MOVEFILE_WRITE_THROUGH)){DeleteFileW(name);return 7;}
 struct Cleanup{std::wstring path;~Cleanup(){DeleteFileW(path.c_str());}} cleanup{model};
 {std::ofstream f{std::filesystem::path(model)};f<<"synthetic non-model fixture";if(!f)return 8;}
 ExperimentalCoreWorkerGate gate; // destroyed before fake file cleanup
 // Internal helper can be exercised with a benign synthetic executable;
 // the actual Godot binding cannot supply arbitrary paths, only signed provider.
 if(!gate.start_signed_default(exe,model))return 9;
 const ULONGLONG deadline=GetTickCount64()+7000;auto state=gate.poll();
 while(state==ExperimentalCoreWorkerGate::State::starting&&GetTickCount64()<deadline){Sleep(20);state=gate.poll();}
 if(state!=ExperimentalCoreWorkerGate::State::listener_owned_no_generation||!gate.active())return 10;
 if(gate.start_signed_default(exe,model))return 11;
 const ULONGLONG stop=GetTickCount64()+4000;state=gate.retire();
 while(state==ExperimentalCoreWorkerGate::State::retiring&&GetTickCount64()<stop){Sleep(10);state=gate.poll();}
 if(state!=ExperimentalCoreWorkerGate::State::inactive||gate.active())return 12;
 std::cout<<"OWNED_CORE_EXPERIMENTAL_GATE_WINDOWS_PASS invalid_paths_refused=true fixed_args_private_key=true listener_owned_no_generation=true double_start_refused=true retired=true no_model=true\n";
}
