#include "owner_private_diagnostic.h"
#include <cassert>
#include <iostream>
using namespace trenvoq_owned_bootstrap;
int main() {
	std::array<uint8_t,2> raw={'{','}'};
	std::array<uint8_t,512> signature{};signature[511]=17;
	std::vector<uint8_t> req;
	assert(encode_signed_diagnostic(req,raw.data(),raw.size(),signature.data(),512,"1.5.0.9"));
	assert(req.size()==546 && std::string_view(reinterpret_cast<char *>(req.data()),4)=="TQD1");
	assert(diagnostic_word(req.data()+4)==2 && diagnostic_word(req.data()+8)==2 && diagnostic_word(req.data()+12)==512);
	assert(diagnostic_word(req.data()+16)==1 && diagnostic_word(req.data()+20)==5 && diagnostic_word(req.data()+28)==9 && req.back()==17);
	assert(!encode_signed_diagnostic(req,raw.data(),raw.size(),signature.data(),511,"1.5.0.9"));
	assert(!encode_signed_diagnostic(req,raw.data(),raw.size(),signature.data(),512,"1.5.0.05"));
	DiagnosticHash nonce{}, digest{};nonce[31]=11;digest[31]=25;
	const auto boot=diagnostic_bootstrap(unsigned(req.size()),nonce);
	assert(std::memcmp(boot.data(),"TQP2",4)==0 && diagnostic_word(boot.data()+4)==546 && boot.back()==11);
	const auto command=diagnostic_control(2,2,nonce,digest);
	assert(std::memcmp(command.data(),"TQC2",4)==0 && diagnostic_word(command.data()+4)==2 && command.back()==25);
	DiagnosticReply ack{};std::memcpy(ack.data(),"TQA2",4);ack[47]=11;ack[79]=25;
	diagnostic_word(ack.data()+12,3);
	assert(diagnostic_parsed_only(ack,0,0,nonce,digest));
	assert(!diagnostic_parsed_only(ack,1,1,nonce,digest));
	diagnostic_word(ack.data()+4,2);diagnostic_word(ack.data()+8,2);
	assert(diagnostic_parsed_only(ack,2,2,nonce,digest));
	ack[79]^=1;assert(!diagnostic_parsed_only(ack,2,2,nonce,digest));
	ack[79]^=1;diagnostic_word(ack.data()+12,2);assert(!diagnostic_parsed_only(ack,2,2,nonce,digest));
	std::cout << "TRENVOQ_NATIVE_OWNER_PRIVATE_DIAGNOSTIC_WIRE_OK parsed_only=true truncated_replay_denied=true\n";
}
