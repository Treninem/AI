#pragma once
#include "ordinary_selector_record.h"

namespace trenvoq_ordinary_selector {
struct RecoveryFileStamp {
	uint32_t volume=0,high=0,low=0;
	uint64_t created=0,modified=0,size=0;
};
inline bool exact_recovery_file(const RecoveryFileStamp &expected,const RecoveryFileStamp &seen) {
	return expected.volume&&(expected.high||expected.low)&&expected.created&&expected.modified&&
		expected.size&&expected.size<=limit&&expected.volume==seen.volume&&expected.high==seen.high&&
		expected.low==seen.low&&expected.created==seen.created&&expected.modified==seen.modified&&expected.size==seen.size;
}
// Compare verified snapshot against the actual no-follow reopened object;
// it supplies no filesystem, signed-catalog, lease or startup authority.
inline bool matches_interrupted_first_trial(const Record &expected,const RecoveryFileStamp &initial,
		std::string_view reopened,const RecoveryFileStamp &seen) {
	Record candidate{};
	return expected.phase==Phase::trial&&exact_recovery_file(initial,seen)&&
		decode(reopened,candidate)&&candidate.phase==Phase::trial&&same_pair(expected,candidate);
}
}
