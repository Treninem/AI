#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <string_view>

namespace trenvoq_ordinary_stage {
inline constexpr std::string_view prefix="generation-";
inline constexpr std::size_t leaf_size=27;
using Target=std::array<uint8_t,32>;
using Offer=std::array<uint8_t,4+leaf_size+32>;
using Leaf=std::array<char,leaf_size>;
inline bool decode(const Offer &frame,const Target &expected,Leaf &leaf) {
	leaf={};
	if(std::memcmp(frame.data(),"TQSO",4)||
			std::memcmp(frame.data()+4,prefix.data(),prefix.size())||
			!std::equal(expected.begin(),expected.end(),frame.begin()+4+leaf_size)||
			!std::any_of(expected.begin(),expected.end(),[](auto b){return b!=0;}))return false;
	bool nonzero=false;
	for(std::size_t i=prefix.size();i<leaf_size;++i) {
		const auto c=frame[4+i];
		if(c<'0'||c>'9')return false;
		nonzero|=c!='0';
	}
	if(!nonzero)return false;
	std::copy_n(frame.begin()+4,leaf_size,leaf.begin());
	return true;
}
}
