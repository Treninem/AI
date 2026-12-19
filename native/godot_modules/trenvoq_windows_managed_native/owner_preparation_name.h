#ifndef TRENVOQ_WINDOWS_OWNER_PREPARATION_NAME_H
#define TRENVOQ_WINDOWS_OWNER_PREPARATION_NAME_H
#include <array>
#include <cstdint>
#include <string>
#include <string_view>
namespace trenvoq_owned_bootstrap {
inline std::string preparation_namespace_message(std::string_view canonical_install_utf8,
		std::array<uint32_t,3> volume_file_id,std::string_view bridge_sha) {
	if (canonical_install_utf8.empty() || canonical_install_utf8.size()>4096 || bridge_sha.size()!=64 ||
			!volume_file_id[0] || (!volume_file_id[1] && !volume_file_id[2])) return {};
	for (unsigned char c:canonical_install_utf8) if(c<0x20 || c==0x7f) return {};
	for (char c:bridge_sha) if(!((c>='0'&&c<='9')||(c>='a'&&c<='f')))return {};
	std::string out("trenvoq-private-sibling-v2\n");out.append(canonical_install_utf8);out+='\n';
	constexpr char hex[]="0123456789abcdef";
	for (unsigned j=0;j<3;++j) {
		if(j==1)out+=':'; // C# SiblingNamespace uses volume:highlow (no second separator).
		for (int shift=28;shift>=0;shift-=4)out+=hex[(volume_file_id[j]>>shift)&0xfu];
	}
	out+='\n';out.append(bridge_sha);out+='\n';
	return out;
}
}
#endif
