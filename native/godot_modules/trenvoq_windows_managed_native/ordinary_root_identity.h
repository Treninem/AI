#ifndef TQ_ORDINARY_ROOT_IDENTITY
#define TQ_ORDINARY_ROOT_IDENTITY
#include <array>
#include <cstdint>
#include <string_view>

namespace trenvoq_ordinary_root_identity {
enum class Match : uint8_t { unresolved, same_installed_object, distinct_pinned_object };
struct Observation {
	// Native caller supplies only FILE_NAME_NORMALIZED | VOLUME_NAME_GUID
	// paths of held plain files, never accepts strings as identity by itself.
	std::wstring_view canonical;
	std::array<uint32_t,3> file_id{}; // volume serial, file id high, low
};
inline bool canonical_file(const Observation &x) {
	constexpr std::wstring_view prefix=LR"(\\?\Volume{)";
	if(x.canonical.size()<50||x.canonical.size()>4095||x.canonical.substr(0,prefix.size())!=prefix||
			!x.file_id[0]||(!x.file_id[1]&&!x.file_id[2]))return false;
	const auto guid=x.canonical.substr(prefix.size(),36);
	for(size_t i=0;i<guid.size();++i) {
		const wchar_t c=guid[i];
		const bool hyphen=i==8||i==13||i==18||i==23;
		if(hyphen?c!=L'-':!((c>=L'0'&&c<=L'9')||(c>=L'a'&&c<=L'f')||(c>=L'A'&&c<=L'F')))return false;
	}
	if(x.canonical.substr(prefix.size()+36,2)!=LR"(}\)")return false;
	auto walk=x.canonical.substr(prefix.size()+38);
	while(!walk.empty()) {
		const auto end=walk.find(L'\\');
		const auto leaf=walk.substr(0,end);
		if(leaf.empty()||leaf==L"."||leaf==L".."||leaf.back()==L'.'||leaf.back()==L' ')return false;
		for(wchar_t c:leaf)if(c<0x20||c==L'/'||c==L':'||c==L'?'||c==L'*'||c==L'<'||c==L'>'||c==L'|'||c==L'"')return false;
		if(end==std::wstring_view::npos)return true;
		walk.remove_prefix(end+1);
	}
	return false;
}
// This is an identity comparison, not a launch, legacy fallback, or signer.
inline Match compare(const Observation &expected,const Observation &mapped) {
	if(!canonical_file(expected)||!canonical_file(mapped))return Match::unresolved;
	const bool path=expected.canonical==mapped.canonical;
	const bool identity=expected.file_id==mapped.file_id;
	if(path!=identity)return Match::unresolved;
	return path?Match::same_installed_object:Match::distinct_pinned_object;
}
}
#endif
