#include "ordinary_prior_startup_policy.h"
#include "ordinary_interrupted_trial.h"
#include <cassert>
#include <iostream>
using namespace trenvoq_ordinary_prior;
using Match=trenvoq_ordinary_root_identity::Match;
// Bind every release build to its canonical version before native compilation.
#ifdef TRENVOQ_EXPECTED_MAINTENANCE_VERSION
static_assert(version_scope(TRENVOQ_EXPECTED_MAINTENANCE_VERSION,true,false)!=VersionScope::denied,
              "Current release version lacks the exact native startup admission scope");
static_assert(!permits_private_workspace(version_scope(TRENVOQ_EXPECTED_MAINTENANCE_VERSION,true,false)),
              "A maintenance version must not acquire managed workspace authority");
static_assert(version_scope(TRENVOQ_EXPECTED_MAINTENANCE_VERSION,false,false)==VersionScope::denied);
static_assert(version_scope(TRENVOQ_EXPECTED_MAINTENANCE_VERSION,true,true)==VersionScope::denied);
#endif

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
	for(bool read:{false,true})for(bool owner:{false,true}) {
		assert(version_scope("1.5.0.5",read,owner)==VersionScope::original_1505);
		assert(version_scope("1.5.1.0",read,owner)==(read&&!owner?VersionScope::clean_legacy_1510:VersionScope::denied));
		assert(version_scope("1.5.1.1",read,owner)==(read&&!owner?VersionScope::clean_legacy_1511:VersionScope::denied));
		assert(version_scope("1.5.1.2",read,owner)==(read&&!owner?VersionScope::clean_legacy_1512:VersionScope::denied));
		assert(version_scope("1.5.1.3",read,owner)==(read&&!owner?VersionScope::clean_legacy_1513:VersionScope::denied));
		assert(version_scope("1.5.1.4",read,owner)==(read&&!owner?VersionScope::clean_legacy_1514:VersionScope::denied));
		assert(version_scope("1.5.1.5",read,owner)==(read&&!owner?VersionScope::clean_legacy_1515:VersionScope::denied));
		assert(version_scope("1.6.0.0",read,owner)==(read&&!owner?VersionScope::clean_legacy_1600:VersionScope::denied));
		assert(version_scope("1.6.0.1",read,owner)==(read&&!owner?VersionScope::clean_legacy_1601:VersionScope::denied));
		assert(version_scope("1.6.0.2",read,owner)==(read&&!owner?VersionScope::clean_legacy_1602:VersionScope::denied));
		assert(version_scope("1.6.0.3",read,owner)==(read&&!owner?VersionScope::clean_legacy_1603:VersionScope::denied));
		assert(version_scope("1.6.1.0",read,owner)==(read&&!owner?VersionScope::clean_legacy_1610:VersionScope::denied));
		for(auto v:{"","1.5.0.4","1.5.1.6","1.5.2.0","1.6.0.4","1.6.1.1","1.6.10.0","1.6.1.0 ","9.9.9.9"})assert(version_scope(v,read,owner)==VersionScope::denied);
	}
	assert(permits_private_workspace(VersionScope::original_1505));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1510));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1511));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1512));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1513));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1514));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1515));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1600));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1601));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1602));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1603));
	assert(!permits_private_workspace(VersionScope::clean_legacy_1610));
	assert(!permits_private_workspace(VersionScope::denied));
	using namespace trenvoq_ordinary_selector;
	Record r;r.previous[0]=1;r.next[0]=2;
	std::string leaf="generation-0000000000000003";std::copy(leaf.begin(),leaf.end(),r.slot.begin());
	auto stable=r;stable.phase=Phase::known_good;
	RecoveryFileStamp snap{1,2,3,4,5,encode(r).size()};
	assert(matches_interrupted_first_trial(r,snap,encode(r),snap));
	assert(!matches_interrupted_first_trial(r,snap,encode(stable),snap));
	std::cout<<"TYPED_PRIOR_POLICY_PASS original and maintenance version scopes\n";
}
