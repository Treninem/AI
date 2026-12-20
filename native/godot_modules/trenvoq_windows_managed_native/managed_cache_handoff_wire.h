#ifndef TRENVOQ_NATIVE_CACHE_HANDOFF_WIRE_H
#define TRENVOQ_NATIVE_CACHE_HANDOFF_WIRE_H
#include <array>
#include <algorithm>
#include <cstdint>

namespace trenvoq_owned_bootstrap::managed_cache_handoff {
using Digest=std::array<uint8_t,32>;
using Receipt=std::array<uint8_t,76>;
using Ack=std::array<uint8_t,68>;

inline bool encode(Receipt &out,uint64_t remote,const Digest &challenge,const Digest &target) {
	out={};
	if(!remote||remote>UINT32_MAX||(remote&3))return false;
	const std::array<uint8_t,4> tag={'T','Q','H','3'};
	std::copy(tag.begin(),tag.end(),out.begin());
	for(unsigned i=0;i<8;++i)out[4+i]=uint8_t(remote>>(8*i));
	std::copy(challenge.begin(),challenge.end(),out.begin()+12);
	std::copy(target.begin(),target.end(),out.begin()+44);
	return true;
}
inline bool valid_ack(const Ack &ack,const Digest &challenge,const Digest &target) {
	const std::array<uint8_t,4> tag={'T','Q','H','A'};
	return std::equal(tag.begin(),tag.end(),ack.begin()) &&
		std::equal(challenge.begin(),challenge.end(),ack.begin()+4)&&
		std::equal(target.begin(),target.end(),ack.begin()+36);
}
} // namespace trenvoq_owned_bootstrap::managed_cache_handoff
#endif
