#include "tuple_policy.hpp"
#include <iostream>
#include <stdexcept>
using namespace p3;
void req(bool v){if(!v)throw std::runtime_error("tuple policy");}
int main(){
    const Tuple t{1,1,100,200};const Row c{t,10,true},s{reverse(t),20,true};
    req(check(t,{c,s},10,20)==Verdict::verified);
    req(check(t,{c},10,20)==Verdict::missing);
    req(check(t,{s},10,20)==Verdict::missing);
    req(check(t,{c,s,s},10,20)==Verdict::foreign_or_ambiguous);
    req(check(t,{c,c,s},10,20)==Verdict::foreign_or_ambiguous);
    req(check(t,{c,s},10,30)==Verdict::foreign_or_ambiguous);
    req(check(t,{c,s},30,20)==Verdict::foreign_or_ambiguous);
    auto closed=s;closed.established=false;req(check(t,{c,closed},10,20)==Verdict::foreign_or_ambiguous);
    auto unrelated=s;++unrelated.tuple.remote_port;req(check(t,{c,s,unrelated},10,20)==Verdict::verified);
    req(check(t,{c,s},10,10)==Verdict::foreign_or_ambiguous);
    std::cout<<"P3B_PORTABLE_TUPLE_PASS controls=10 no_windows=true\n";
}
