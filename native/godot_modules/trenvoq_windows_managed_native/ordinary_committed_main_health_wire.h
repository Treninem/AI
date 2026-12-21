#ifndef TQ_ORDINARY_MAIN_HEALTH_WIRE
#define TQ_ORDINARY_MAIN_HEALTH_WIRE
#include "ordinary_candidate_probation_wire.h"
namespace trenvoq_ordinary_main_health {
// Payload only; this type does not establish a grant or authenticate peer.
using Wire=trenvoq_probation::Receipt;
inline bool encode(Wire &out,const trenvoq_probation::Challenge &challenge,
		std::string_view manifest,std::string_view image,uint64_t image_bytes) {
	out={};
	const std::string_view slot(reinterpret_cast<const char*>(challenge.data()+44),27);
	if(std::memcmp(challenge.data(),"TQGC",4)!=0||!trenvoq_probation::slot(slot)||
			!trenvoq_probation::nonzero(challenge.data()+4,16)||
			!trenvoq_probation::le(challenge.data()+32,4)||!trenvoq_probation::le(challenge.data()+36,8)||
			!trenvoq_probation::receipt(out,challenge,manifest,image,image_bytes))return false;
	std::memcpy(out.data(),"TQMH",4);out[131]=2;return true;
}
}
#endif
