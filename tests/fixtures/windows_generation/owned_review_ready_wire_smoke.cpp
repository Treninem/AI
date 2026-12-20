#include "../../../native/godot_modules/trenvoq_windows_managed_native/owned_review_ready_wire.h"
#include <cassert>
int main() {
 using namespace trenvoq_fixture_main_ticket;
 ReadyWire w{}; w[0]='T';w[1]='Q';w[2]='M';w[3]='R';w[4]=42;w[8]=77;w[112]=1;
 ApprovedTicket ticket{std::string(64,'a'),std::string(64,'b'),std::string(64,'c'),std::string(64,'d')};
 for(std::size_t i=0;i<32;++i){w[16+i]=0xdd;w[48+i]=0xbb;w[80+i]=0xcc;}
 assert(check_owned_main_packet(w,ticket,42,77)==ReadyVerdict::actual_main);
 assert(check_owned_main_packet(w,ticket,41,77)==ReadyVerdict::invalid);
 assert(check_owned_main_packet(w,ticket,42,78)==ReadyVerdict::invalid);
 for(std::size_t i: {0,4,8,16,48,80,112,113,127}) {
   auto bad=w;bad[i]^=1;assert(check_owned_main_packet(bad,ticket,42,77)==ReadyVerdict::invalid);
 }
 assert(check_owned_main_packet({},ticket,42,77)==ReadyVerdict::invalid);
}
