#include "ordinary_prior_startup_policy.h"
#include "ordinary_interrupted_trial.h"
#include <cassert>
#include <iostream>
using namespace trenvoq_ordinary_prior;
using Match=trenvoq_ordinary_root_identity::Match;
int main() {
	auto allow=[](Match m,bool absent,bool outside,bool lease) {
		return proves_absence(m,absent?MissingState::exact_file_not_found:MissingState::other,outside,lease);
	};
	for(auto alias:{Match::unresolved,Match::distinct_pinned_object})
		for(bool ns:{false,true})for(bool l:{false,true})assert(!allow(alias,true,ns,l));
	const auto same=Match::same_installed_object;
	assert(allow(same,true,true,false));
	assert(allow(same,true,false,true));
	assert(!allow(same,true,false,false));
	assert(!allow(same,false,false,true));
	assert(!allow(same,false,true,true));
	using namespace trenvoq_ordinary_selector;
	Record r;r.previous[0]=1;r.next[0]=2;
	std::string leaf="generation-0000000000000003";std::copy(leaf.begin(),leaf.end(),r.slot.begin());
	auto stable=r;stable.phase=Phase::known_good;
	RecoveryFileStamp snap{1,2,3,4,5,encode(r).size()};
	assert(matches_interrupted_first_trial(r,snap,encode(r),snap));
	assert(!matches_interrupted_first_trial(r,snap,encode(stable),snap));
	std::cout<<"TYPED_PRIOR_POLICY_PASS 15 cases\n";
}
