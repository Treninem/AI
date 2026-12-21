#ifndef TQ_ORDINARY_REGISTERED_ROOT_H
#define TQ_ORDINARY_REGISTERED_ROOT_H
#include <string_view>
namespace trenvoq_ordinary_registered_root {
constexpr wchar_t fold(wchar_t c) noexcept {
    return c>=L'A'&&c<=L'Z'?wchar_t(c+(L'a'-L'A')):c;
}
constexpr bool ascii_ci(std::wstring_view a,std::wstring_view b) noexcept {
    if(a.size()!=b.size())return false;
    for(size_t i=0;i<a.size();++i) if(fold(a[i])!=fold(b[i]))return false;
    return true;
}
constexpr bool reserved(std::wstring_view s) noexcept {
    if(ascii_ci(s,L".tq-generations")||ascii_ci(s,L"TRENVOQ.ManagedUpdate")||
       ascii_ci(s,L"owner.lease")||ascii_ci(s,L"active"))return true;
    const auto stem=s.substr(0,s.find(L'.'));
    if(ascii_ci(stem,L"CON")||ascii_ci(stem,L"PRN")||ascii_ci(stem,L"AUX")||
       ascii_ci(stem,L"NUL")||ascii_ci(stem,L"CONIN$")||ascii_ci(stem,L"CONOUT$"))return true;
    if(stem.size()==4&&(ascii_ci(stem.substr(0,3),L"COM")||ascii_ci(stem.substr(0,3),L"LPT"))) {
        const wchar_t n=stem[3];
        return (n>=L'0'&&n<=L'9')||n==L'\u00b9'||n==L'\u00b2'||n==L'\u00b3';
    }
    return false;
}
constexpr bool root_shape(std::wstring_view s) noexcept {
    // Candidate only. This is not a filesystem check or a startup grant.
    if(s.size()<4||s.size()>1024||fold(s[0])<L'a'||fold(s[0])>L'z'||s[1]!=L':'||
       s[2]!=L'\\'||s.back()==L'\\')return false;
    s.remove_prefix(3);
    while(!s.empty()) {
        auto sep=s.find(L'\\');
        const auto part=s.substr(0,sep);
        if(part.empty()||part==L"."||part==L".."||part.size()>255||
           part.front()==L' '||part.back()==L' '||part.back()==L'.'||reserved(part))return false;
        for(wchar_t c:part) if(c<0x20||c==L'/'||c==L':'||c==L'<'||c==L'>'||
                             c==L'?'||c==L'*'||c==L'|'||c==L'"'||c==L'~')return false;
        if(sep==s.npos)break;
        s.remove_prefix(sep+1);
    }
    return true;
}
constexpr bool matches_selected_executable(std::wstring_view registry_root,
                                          std::wstring_view process_mapped) noexcept {
    constexpr std::wstring_view leaf=LR"(\AuroraFox.exe)";
    // Registry is a hint, never a trusted path. Exact match is intentionally
    // case-sensitive; the subsequent native pinning must prove file identity.
    return root_shape(registry_root)&&process_mapped.size()==registry_root.size()+leaf.size()&&
           process_mapped.substr(0,registry_root.size())==registry_root&&
           process_mapped.substr(registry_root.size())==leaf;
}
}
#endif
