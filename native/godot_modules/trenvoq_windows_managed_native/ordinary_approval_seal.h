#ifndef TRENVOQ_WINDOWS_ORDINARY_APPROVAL_SEAL_H
#define TRENVOQ_WINDOWS_ORDINARY_APPROVAL_SEAL_H
#include "signed_owner_inventory.h"
#include <array>
#include <cstdint>

namespace trenvoq_owned_bootstrap {
namespace ordinary_seal {
using Wire=std::array<uint8_t,96>;
using Digest=std::array<uint8_t,32>;
inline bool encode(const owner_inventory::ApprovedOrdinaryTarget &target,const Digest &envelopes,Wire &out) {
	if(!target.valid())return false;
	bool any=false;
	for(const auto b:envelopes)any=any||b!=0;
	if(!any)return false;
	out={};
	out[0]='T';out[1]='Q';out[2]='E';out[3]='3';
	std::string_view version=target.version;
	for(unsigned i=0;i<4;++i) {
		const auto end=version.find('.');
		unsigned value=0;
		for(char ch:version.substr(0,end))value=value*10+unsigned(ch-'0');
		out[4+2*i]=uint8_t(value);
		out[5+2*i]=uint8_t(value>>8);
		if(i<3)version.remove_prefix(end+1);
	}
	const auto hex=[](const char c){return c<='9'?c-'0':10+c-'a';};
	const auto copy=[&](std::string_view value,std::size_t offset){
		for(std::size_t i=0;i<value.size()/2;++i)out[offset+i]=uint8_t(16*hex(value[2*i])+hex(value[2*i+1]));
	};
	copy(target.commit,12);
	copy(target.manifest,32);
	for(std::size_t i=0;i<envelopes.size();++i)out[64+i]=envelopes[i];
	return true;
}
using Exchange=std::array<uint8_t,132>;
using Confirmation=std::array<uint8_t,68>;

inline bool frame_for_authenticated_peer(const Wire &approval,const Digest &nonce,Exchange &out) {
	if(approval[0]!='T'||approval[1]!='Q'||approval[2]!='E'||approval[3]!='3')return false;
	bool any=false;
	for(const auto b:nonce)any=any||b!=0;
	if(!any)return false;
	out={};
	out[0]='T';out[1]='Q';out[2]='E';out[3]='P';
	for(std::size_t i=0;i<nonce.size();++i)out[4+i]=nonce[i];
	for(std::size_t i=0;i<approval.size();++i)out[36+i]=approval[i];
	return true;
}

inline bool exact_peer_confirmation(const Confirmation &answer,const Digest &nonce,const Wire &approval) {
	unsigned diff=(answer[0]^'T')|(answer[1]^'Q')|(answer[2]^'E')|(answer[3]^'A');
	for(std::size_t i=0;i<nonce.size();++i) {
		diff|=answer[4+i]^nonce[i];
		// Exact signed envelope digest commits to every body/signature,
		// including version and manifest identity already reviewed above.
		diff|=answer[36+i]^approval[64+i];
	}
	return diff==0;
}
} // namespace ordinary_seal
} // namespace trenvoq_owned_bootstrap
#endif
