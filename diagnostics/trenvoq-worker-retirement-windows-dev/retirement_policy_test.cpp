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
}
