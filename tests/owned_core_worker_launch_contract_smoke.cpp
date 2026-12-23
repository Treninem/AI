#include "../native/godot_modules/trenvoq_windows_managed_native/owned_core_worker_launch_contract.h"
#include <algorithm>
#include <iostream>
using namespace trenvoq_core_worker;
int main(){std::vector<std::wstring> args;
 if(!fixed_llama_argv(L"C:\\Models\\known profile.gguf",18766,true,args))return 1;
 const std::vector<std::wstring> exact={L"-m",L"C:\\Models\\known profile.gguf",L"--host",L"127.0.0.1",L"--port",L"18766",L"--ctx-size",L"4096",L"--parallel",L"1",L"--threads",L"2",L"--threads-batch",L"2",L"--batch-size",L"32",L"--ubatch-size",L"16",L"--alias",L"AuroraFox-Core",L"--jinja",L"--cache-ram",L"0"};
 if(args!=exact)return 2;
 if(!fixed_llama_argv(L"\\\\?\\C:\\Models\\known.gguf",8766,false,args)||std::find(args.begin(),args.end(),L"--cache-ram")!=args.end())return 3;
 for(const auto &bad:{L"relative.gguf",L"\\\\server\\x.gguf",L"C:\\Models\\..\\x.gguf",L"C:\\Models\\x.exe",L"C:\\x\"--host evil.gguf",L"C:\\x\n.gguf",L"C:\\x.gguf:alternate.gguf",L"C:\\x/y.gguf",L"\\\\?\\1:\\x.gguf"})if(fixed_llama_argv(bad,8766,false,args))return 4;
 if(fixed_llama_argv(L"C:\\x.gguf",0,false,args)||fixed_llama_argv(L"C:\\x.gguf",65536,false,args))return 5;
 std::cout<<"OWNED_CORE_FIXED_ARGV_PASS loopback=true context4096=true parallel1=true bounded_profiles=true\n";
}
