#pragma once
// Review-only fixed-width locator. Decoding validates shape, never authority.
#include <array>
#include <cstddef>
#include <cstdint>
namespace trenvoq_owned_lease {
using Wire=std::array<std::uint8_t,96>;
struct Claim {
	std::uint32_t pid=0;
	std::uint64_t born=0;
	std::array<std::uint64_t,4> inherited{}; // installed dir, mapped image, private peer, original lease
	std::array<std::uint8_t,32> target{};   // already verified target-manifest SHA-256
};
inline bool valid(const Claim &c) {
	if (!c.pid || !c.born) return false;
	bool target=false;
	for (auto b:c.target) target|=b!=0;
	for (std::size_t i=0;i<c.inherited.size();++i) {
		const auto v=c.inherited[i];
		if (!v || v>0xffffffffu || (v & 3u)) return false;
		for (std::size_t j=0;j<i;++j) if (v==c.inherited[j]) return false;
	}
	return target;
}
inline Wire encode(const Claim &c) {
	Wire w{};
	if (!valid(c)) return w;
	w[0]='T';w[1]='Q';w[2]='L';w[3]='1';
	auto put=[&](std::size_t off,std::size_t n,std::uint64_t v) {
		for (std::size_t i=0;i<n;++i) w[off+i]=std::uint8_t(v>>(8*i));
	};
	put(4,4,c.pid);put(8,8,c.born);
	for (std::size_t i=0;i<4;++i) put(16+i*8,8,c.inherited[i]);
	for (std::size_t i=0;i<32;++i) w[48+i]=c.target[i];
	return w;
}
inline bool decode(const Wire &w,Claim &out) {
	out={};
	if (w[0]!='T'||w[1]!='Q'||w[2]!='L'||w[3]!='1') return false;
	for (std::size_t i=80;i<w.size();++i) if(w[i]) return false;
	auto scalar=[&](std::size_t off,std::size_t n) {
		std::uint64_t v=0;
		for (std::size_t i=0;i<n;++i) v|=std::uint64_t(w[off+i])<<(8*i);
		return v;
	};
	Claim c{}; c.pid=std::uint32_t(scalar(4,4)); c.born=scalar(8,8);
	for(std::size_t i=0;i<4;++i)c.inherited[i]=scalar(16+i*8,8);
	for(std::size_t i=0;i<32;++i)c.target[i]=w[48+i];
	if(!valid(c))return false;
	out=c;
	return true;
}
}
