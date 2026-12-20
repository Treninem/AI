#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <string_view>
namespace trenvoq_owned_candidate {
using Hash=std::array<std::uint8_t,32>;
using Offer=std::array<std::uint8_t,96>;
using LeaseId=std::array<std::uint32_t,3>;
struct Claim {std::array<char,16> sequence{};LeaseId lease{};Hash manifest{},nonce{};};
inline bool valid(const Claim &c) {
	bool d=false,m=false,n=false;
	for(char v:c.sequence){if(v<'0'||v>'9')return false; d|=v!='0';}
	for(auto v:c.manifest)m|=v!=0;
	for(auto v:c.nonce)n|=v!=0;
	return d&&m&&n&&c.lease[0]!=0&&(c.lease[1]!=0||c.lease[2]!=0);
}
inline Offer encode(const Claim &c) {
	Offer out{};
	if(!valid(c))return out;
	out[0]='T';out[1]='Q';out[2]='S';out[3]='O';
	for(std::size_t i=0;i<16;++i)out[4+i]=std::uint8_t(c.sequence[i]);
	for(std::size_t i=0;i<3;++i)for(std::size_t j=0;j<4;++j)out[20+i*4+j]=std::uint8_t(c.lease[i]>>(j*8));
	for(std::size_t i=0;i<32;++i){out[32+i]=c.manifest[i];out[64+i]=c.nonce[i];}
	return out;
}
inline bool decode(const Offer &wire,Claim &out) {
	out={};
	if(wire[0]!='T'||wire[1]!='Q'||wire[2]!='S'||wire[3]!='O')return false;
	Claim c{};
	for(std::size_t i=0;i<16;++i)c.sequence[i]=char(wire[4+i]);
	for(std::size_t i=0;i<3;++i)for(std::size_t j=0;j<4;++j)c.lease[i]|=std::uint32_t(wire[20+i*4+j])<<(j*8);
	for(std::size_t i=0;i<32;++i){c.manifest[i]=wire[32+i];c.nonce[i]=wire[64+i];}
	if(!valid(c))return false;
	out=c;return true;
}
inline bool bound_to(const Claim &c,const LeaseId &lease,const Hash &nonce,std::string_view digest) {
	if(!valid(c)||c.lease!=lease||c.nonce!=nonce||digest.size()!=64)return false;
	constexpr char hex[]="0123456789abcdef";
	for(std::size_t i=0;i<c.manifest.size();++i)
		if(digest[2*i]!=hex[c.manifest[i]>>4]||digest[2*i+1]!=hex[c.manifest[i]&15])return false;
	return true;
}
}
