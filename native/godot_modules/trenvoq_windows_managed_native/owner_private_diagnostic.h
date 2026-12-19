#ifndef TRENVOQ_WINDOWS_OWNER_PRIVATE_DIAGNOSTIC_H
#define TRENVOQ_WINDOWS_OWNER_PRIVATE_DIAGNOSTIC_H
#include "signed_owner_inventory.h"
#include <cstddef>
#include <cstdint>
#include <array>
#include <cstring>
#include <vector>

namespace trenvoq_owned_bootstrap {
using DiagnosticHash=std::array<uint8_t,32>;
using DiagnosticReply=std::array<uint8_t,80>;
inline void diagnostic_word(uint8_t *p,uint32_t n) {
	for (unsigned i=0;i<4;++i) p[i]=uint8_t(n>>(8*i));
}
inline uint32_t diagnostic_word(const uint8_t *p) {
	uint32_t n=0; for(unsigned i=0;i<4;++i)n|=uint32_t(p[i])<<(8*i);return n;
}
inline bool encode_signed_diagnostic(std::vector<uint8_t> &out,const uint8_t *raw,size_t amount,
		const uint8_t *sig,size_t sig_size,std::string_view version) {
	if (!raw || !sig || amount<2 || amount>8u*1024u*1024u || sig_size!=512 ||
			!owner_inventory::version_after_05(version)) return false;
	out.resize(32+amount+sig_size);
	std::memcpy(out.data(),"TQD1",4);
	diagnostic_word(out.data()+4,2);
	diagnostic_word(out.data()+8,uint32_t(amount));
	diagnostic_word(out.data()+12,512);
	for (unsigned i=0;i<4;++i) {
		const auto pos=version.find('.');
		const auto part=version.substr(0,pos);
		uint32_t n=0;
		for (char c:part)n=n*10+uint32_t(c-'0');
		diagnostic_word(out.data()+16+i*4,n);
		if (i!=3) version.remove_prefix(pos+1);
	}
	std::memcpy(out.data()+32,raw,amount);
	std::memcpy(out.data()+32+amount,sig,sig_size);
	return true;
}
inline std::array<uint8_t,40> diagnostic_bootstrap(uint32_t size,const DiagnosticHash &nonce) {
	std::array<uint8_t,40> out{};
	std::memcpy(out.data(),"TQP2",4);
	diagnostic_word(out.data()+4,size);
	std::memcpy(out.data()+8,nonce.data(),nonce.size());
	return out;
}
inline std::array<uint8_t,76> diagnostic_control(uint32_t sequence,uint32_t operation,
		const DiagnosticHash &nonce,const DiagnosticHash &binding) {
	std::array<uint8_t,76> out{};
	std::memcpy(out.data(),"TQC2",4);
	diagnostic_word(out.data()+4,sequence);
	diagnostic_word(out.data()+8,operation);
	std::memcpy(out.data()+12,nonce.data(),nonce.size());
	std::memcpy(out.data()+44,binding.data(),binding.size());
	return out;
}
inline bool diagnostic_parsed_only(const DiagnosticReply &reply,uint32_t sequence,uint32_t operation,
		const DiagnosticHash &nonce,const DiagnosticHash &binding) {
	if (!((sequence==0&&operation==0)||(sequence==1&&operation==1)||(sequence==2&&operation==2)) ||
			std::memcmp(reply.data(),"TQA2",4)!=0 || diagnostic_word(reply.data()+4)!=sequence ||
			diagnostic_word(reply.data()+8)!=operation || diagnostic_word(reply.data()+12)!=3) return false;
	uint8_t diff=0, nonce_nonzero=0, binding_nonzero=0;
	for (size_t i=0;i<32;++i) {
		diff|=(reply[16+i]^nonce[i])|(reply[48+i]^binding[i]);
		nonce_nonzero|=nonce[i];binding_nonzero|=binding[i];
	}
	return diff==0 && nonce_nonzero && binding_nonzero;
}
}
#endif
