#pragma once
#include <array>
#include <cstddef>
#include <cstdint>

namespace trenvoq_owned_cache_control {
constexpr std::size_t HeaderBytes=112, SignatureBytes=512;
constexpr uint32_t MaxCatalog=8u*1024u*1024u, MaxDescriptor=16384u;
enum class Slot : std::size_t { Install, Image, Peer, ReadOnlyWorkspace, HelperParent, HelperImage, OriginalLease, Count };
struct Control {
	uint32_t owner_pid=0;
	uint64_t owner_birth=0;
	std::array<uint64_t,static_cast<std::size_t>(Slot::Count)> locators{};
	std::array<uint32_t,3> lengths{};
	std::array<uint8_t,16> route{};
};
using Header=std::array<uint8_t,HeaderBytes>;
inline bool encode_header(const Control &c,Header &result) {
	if(!c.owner_pid||!c.owner_birth)return false;
	for(std::size_t i=0;i<c.locators.size();++i) {
		if(c.locators[i]<4||c.locators[i]>INT64_MAX||(c.locators[i]&3))return false;
		for(std::size_t j=0;j<i;++j)if(c.locators[i]==c.locators[j])return false;
	}
	for(std::size_t i=0;i<c.lengths.size();++i)
		if(c.lengths[i]<2||c.lengths[i]>(i==2?MaxDescriptor:MaxCatalog))return false;
	bool any=false;
	for(uint8_t x:c.route)any=any||(x!=0);
	if(!any)return false;
	Header h{};
	h[0]='T';h[1]='Q';h[2]='B';h[3]='3';
	const auto put=[&](std::size_t p,uint64_t n,unsigned count) {
		for(unsigned i=0;i<count;++i)h[p+i]=uint8_t(n>>(8*i));
	};
	put(8,c.owner_pid,4);put(16,c.owner_birth,8);
	for(std::size_t i=0;i<c.locators.size();++i)put(24+8*i,c.locators[i],8);
	for(std::size_t i=0;i<c.lengths.size();++i)put(80+4*i,c.lengths[i],4);
	for(std::size_t i=0;i<c.route.size();++i)h[96+i]=c.route[i];
	result=h;
	return true;
}
}
