#ifndef TRENVOQ_OWNED_CORE_WORKER_COMMANDLINE_H
#define TRENVOQ_OWNED_CORE_WORKER_COMMANDLINE_H
#include <string>
#include <vector>
namespace trenvoq_core_worker {
// Windows CRT argv quoting: backslashes immediately preceding quotes or
// closing delimiter must be doubled. No shell is ever used.
inline bool append_arg(std::wstring &out, const std::wstring &arg) {
    if (arg.find(L'\0') != std::wstring::npos || arg.find(L'\r') != std::wstring::npos || arg.find(L'\n') != std::wstring::npos) return false;
    if (!out.empty()) out.push_back(L' ');
    out.push_back(L'"');
    size_t slashes=0;
    for (wchar_t ch:arg) {
        if (ch==L'\\') { ++slashes; continue; }
        if (ch==L'"') { out.append(slashes*2+1,L'\\');out.push_back(L'"'); }
        else { out.append(slashes,L'\\');out.push_back(ch); }
        slashes=0;
    }
    out.append(slashes*2,L'\\');out.push_back(L'"');
    return out.size()<32767;
}
inline bool commandline(const std::wstring &exe, const std::vector<std::wstring> &args, std::wstring &out) {
    out.clear();
    if(exe.empty() || !append_arg(out,exe)) return false;
    for(const auto &arg:args) if(!append_arg(out,arg)) { out.clear();return false; }
    return true;
}
}
#endif
