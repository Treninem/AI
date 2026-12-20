#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <string_view>
namespace trenvoq_review_parts {
using Frame=std::array<uint8_t,84>;
struct Demand {std::array<char,64> digest{}; std::uint32_t index=0,count=0;std::uint64_t offset=0;};
inline bool parse(const Frame &f,Demand &out) {
	out={};
	if(f[0]!='T'||f[1]!='Q'||f[2]!='D'||f[3]!='R')return false;
	Demand d{};
	for(std::size_t i=0;i<64;++i){
		const auto b=f[4+i];
		if(!((b>='0'&&b<='9')||(b>='a'&&b<='f')))return false;
		d.digest[i]=char(b);
	}
	for(std::size_t j=0;j<4;++j){
		d.index|=std::uint32_t(f[68+j])<<(j*8);
		d.count|=std::uint32_t(f[80+j])<<(j*8);
	}
	for(std::size_t j=0;j<8;++j)d.offset|=std::uint64_t(f[72+j])<<(j*8);
	if(d.index>255||!d.count||d.count>65536u||d.offset>16u*1024u*1024u)return false;
	out=d;return true;
}
inline bool approved_range(const Demand &d,std::string_view blob,uint32_t index,uint64_t exact_offset,uint64_t part_size) {
	return blob==std::string_view(d.digest.data(),d.digest.size())&&d.index==index&&d.offset==exact_offset&&
		d.offset<=part_size&&d.count<=part_size-d.offset;
}
}
