#ifndef TRENVOQ_OWNED_CORE_WORKER_LAUNCH_CONTRACT_H
#define TRENVOQ_OWNED_CORE_WORKER_LAUNCH_CONTRACT_H
#include <string>
#include <vector>
namespace trenvoq_core_worker {
// Internal pure argv builder: callers must derive absolute model path from
// reviewed descriptor/hash and engine from signed committed provider, not
// public user path/input. Only two already qualified resource profiles;
// no free flags, external host, shell, log file, extra model or backend.
inline bool fixed_llama_argv(const std::wstring &verified_model,unsigned private_loopback_port,bool light,std::vector<std::wstring> &out) {
    out.clear();
    if(private_loopback_port==0||private_loopback_port>65535||verified_model.size()<7||verified_model.size()>4096)return false;
    // Basic Windows path shape; canonical identity/immutable file pin must
    // be checked by the signed descriptor/provider *before* this builder.
    const auto letter=[](wchar_t ch){return (ch>=L'A'&&ch<=L'Z')||(ch>=L'a'&&ch<=L'z');};
    const bool drive=verified_model.size()>3&&letter(verified_model[0])&&verified_model[1]==L':'&&verified_model[2]==L'\\';
    const bool canonical=verified_model.compare(0,4,L"\\\\?\\")==0&&verified_model.size()>7&&letter(verified_model[4])&&verified_model[5]==L':'&&verified_model[6]==L'\\';
    if(!drive&&!canonical)return false;
    if(verified_model.find(L':',canonical?6:2)!=std::wstring::npos||verified_model.find(L'/')!=std::wstring::npos)return false;
    if(verified_model.find(L'\0')!=std::wstring::npos||verified_model.find(L'\r')!=std::wstring::npos||verified_model.find(L'\n')!=std::wstring::npos||verified_model.find(L'"')!=std::wstring::npos||verified_model.find(L"\\..\\")!=std::wstring::npos||verified_model.find(L"\\.\\")!=std::wstring::npos)return false;
    if(verified_model.compare(verified_model.size()-5,5,L".gguf")!=0)return false;
    out={L"-m",verified_model,L"--host",L"127.0.0.1",L"--port",std::to_wstring(private_loopback_port),L"--ctx-size",L"4096",L"--parallel",L"1",L"--threads",light?L"2":L"4",L"--threads-batch",light?L"2":L"4",L"--batch-size",light?L"32":L"64",L"--ubatch-size",light?L"16":L"32",L"--alias",L"AuroraFox-Core",L"--jinja"};
    if(light){out.push_back(L"--cache-ram");out.push_back(L"0");}
    return true;
}
}
#endif
