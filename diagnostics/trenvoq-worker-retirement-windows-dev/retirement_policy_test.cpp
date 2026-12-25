#include "retirement_policy.hpp"
#include <cassert>
#include <iostream>
#include <initializer_list>
using namespace p1;
int main() {
    unsigned n=0;
    for(auto root:{Root::none,Root::running,Root::exited,Root::unknown})
    for(auto job:{Job::none,Job::active,Job::empty,Job::unknown})
    for(auto ep:{Endpoint::clear,Endpoint::owned,Endpoint::foreign,Endpoint::unknown})
    for(bool bind:{false,true}) {
        const Evidence e{root,job,ep,bind};
        const bool empty=(root==Root::none&&job==Job::none)||(root==Root::exited&&job==Job::empty);
        assert((decide(e)==Decision::confirmed_empty)==(empty&&ep==Endpoint::clear&&bind));
        assert(can_launch(PriorEpoch::isolated_fresh,false,e)==(empty&&ep==Endpoint::clear&&bind));
        assert(!can_launch(PriorEpoch::unresolved,false,e));
        assert(!can_launch(PriorEpoch::isolated_fresh,true,e));
        if(ep==Endpoint::foreign||ep==Endpoint::unknown||root==Root::unknown||job==Job::unknown)
            assert(decide(e)==Decision::quarantined);
        ++n;
    }
    assert(decide({Root::exited,Job::active,Endpoint::owned,false})==Decision::pending);
    assert(decide({Root::exited,Job::active,Endpoint::clear,false})==Decision::pending);
    assert(decide({Root::exited,Job::empty,Endpoint::owned,false})==Decision::quarantined);
    assert(decide({Root::exited,Job::empty,Endpoint::clear,false})==Decision::quarantined);
    std::cout<<"P1_PORTABLE_POLICY_PASS combinations="<<n<<" explicit=4 windows_api_used=false no_process=true\n";
    unsigned phases=0, new_pending=0;
    for(auto root:{Root::none,Root::running,Root::exited,Root::unknown})
    for(auto job:{Job::none,Job::active,Job::empty,Job::unknown})
    for(auto ep:{Endpoint::clear,Endpoint::owned,Endpoint::foreign,Endpoint::unknown})
    for(bool bind:{false,true})
    for(bool terminating:{false,true})
    for(bool expired:{false,true}){
        const Evidence e{root,job,ep,bind};
        const auto old=decide(e);
        const bool old_transient=old==Decision::quarantined&&terminating&&!expired&&
            root==Root::exited&&job==Job::empty&&(ep==Endpoint::unknown||(ep==Endpoint::clear&&!bind));
        const auto old_observation=old_transient?Decision::pending:old;
        const bool delta=terminating&&!expired&&root==Root::exited&&job==Job::empty&&ep==Endpoint::owned&&!bind;
        const auto actual=retirement_observation(e,terminating,expired);
        assert(actual==(delta?Decision::pending:old_observation));
        assert((actual==Decision::confirmed_empty)==(decide(e)==Decision::confirmed_empty));
        if(actual!=old_observation)++new_pending;
        if(ep==Endpoint::foreign||root==Root::unknown||job==Job::unknown)assert(actual==Decision::quarantined);
        if(delta)assert(!can_launch(PriorEpoch::isolated_fresh,false,e));
        ++phases;
    }
    const Evidence r2{Root::exited,Job::empty,Endpoint::owned,false};
    assert(retirement_observation(r2,true,false)==Decision::pending);
    assert(retirement_observation(r2,true,true)==Decision::quarantined);
    assert(retirement_observation(r2,false,false)==Decision::quarantined);
    assert(retirement_observation({Root::exited,Job::empty,Endpoint::foreign,false},true,false)==Decision::quarantined);
    assert(retirement_observation({Root::exited,Job::empty,Endpoint::clear,false},true,false)==Decision::pending);
    assert(retirement_observation({Root::exited,Job::empty,Endpoint::clear,true},true,false)==Decision::confirmed_empty);
    assert(phases==512&&new_pending==1);
    std::cout<<"P1_R3_RETIREMENT_POLICY_PASS phases="<<phases<<" changed="<<new_pending<<" explicit=6 no_admission_change=true windows_api_used=false\n";
}
