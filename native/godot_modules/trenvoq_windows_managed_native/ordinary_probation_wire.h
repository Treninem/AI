#pragma once
#include "ordinary_stage_offer.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>

namespace trenvoq_ordinary_probation {
using Nonce=std::array<uint8_t,16>;
using Digest=trenvoq_ordinary_stage::Target;
using Leaf=trenvoq_ordinary_stage::Leaf;
using Locator=std::array<uint8_t,20>;
using Challenge=std::array<uint8_t,104>;
using Receipt=std::array<uint8_t,132>;
struct Identity { uint32_t pid=0;uint64_t birth=0; };
template <class Range> bool nonzero(const Range &r) {
	return std::any_of(r.begin(),r.end(),[](auto n){return n!=0;});
}
inline void put(uint8_t *p,uint64_t v,unsigned n) {
	for(unsigned i=0;i<n;++i)p[i]=uint8_t(v>>(i*8u));
}
inline uint64_t get(const uint8_t *p,unsigned n) {
	uint64_t v=0;
	for(unsigned i=0;i<n;++i)v|=uint64_t(p[i])<<(8u*i);
	return v;
}
inline bool valid_leaf(const Leaf &leaf) {
	Digest mock{};mock[0]=1;
	trenvoq_ordinary_stage::Offer frame{};
	std::memcpy(frame.data(),"TQSO",4);
	std::copy(leaf.begin(),leaf.end(),frame.begin()+4);
	std::copy(mock.begin(),mock.end(),frame.begin()+31);
	Leaf parsed{};
	return trenvoq_ordinary_stage::decode(frame,mock,parsed)&&parsed==leaf;
}
inline bool route(const Nonce &nonce,Locator &wire) {
	wire={};
	if(!nonzero(nonce))return false;
	std::memcpy(wire.data(),"TQPL",4);
	std::copy(nonce.begin(),nonce.end(),wire.begin()+4);
	return true;
}
inline bool challenge(const Nonce &nonce,Identity parent,Identity child,const Leaf &slot,
		const std::array<uint32_t,3> &lens,Challenge &frame) {
	frame={};
	if(!nonzero(nonce)||!parent.pid||!child.pid||parent.pid==child.pid||!parent.birth||!child.birth||
			!valid_leaf(slot)||lens[0]<2||lens[0]>8u*1024u*1024u||
			lens[1]<2||lens[1]>8u*1024u*1024u||lens[2]<2||lens[2]>16384)return false;
	std::memcpy(frame.data(),"TQPC",4);
	std::copy(nonce.begin(),nonce.end(),frame.begin()+4);
	put(frame.data()+20,parent.pid,4);put(frame.data()+24,parent.birth,8);
	put(frame.data()+32,child.pid,4);put(frame.data()+36,child.birth,8);
	std::copy(slot.begin(),slot.end(),frame.begin()+44);
	for(unsigned i=0;i<3;++i)put(frame.data()+72+i*4,lens[i],4);
	return true;
}
inline bool main_route(const Nonce &nonce,Locator &wire) {
	if(!route(nonce,wire))return false;
	std::memcpy(wire.data(),"TQGL",4);
	return true;
}
inline bool main_challenge(const Nonce &nonce,Identity parent,Identity child,const Leaf &slot,
		const std::array<uint32_t,3> &lens,uint8_t mode,uint64_t lease,Challenge &frame) {
	frame={};
	if((mode!=2&&mode!=3)||!lease||lease>0x7ffffffcu||(lease&3u)||!challenge(nonce,parent,child,slot,lens,frame))return false;
	std::memcpy(frame.data(),"TQGC",4);frame[71]=mode;put(frame.data()+84,lease,8);
	return true;
}
inline bool matches(const Receipt &answer,const Nonce &nonce,Identity child,const Digest &manifest,
		const Digest &image,uint64_t size,const Leaf &slot) {
	return nonzero(nonce)&&child.pid&&child.birth&&nonzero(manifest)&&nonzero(image)&&size&&
			size<=256u*1024u*1024u&&valid_leaf(slot)&&!std::memcmp(answer.data(),"TQPR",4)&&
			std::equal(nonce.begin(),nonce.end(),answer.begin()+4)&&get(answer.data()+20,4)==child.pid&&
			get(answer.data()+24,8)==child.birth&&std::equal(manifest.begin(),manifest.end(),answer.begin()+32)&&
			std::equal(image.begin(),image.end(),answer.begin()+64)&&get(answer.data()+96,8)==size&&
			std::equal(slot.begin(),slot.end(),answer.begin()+104)&&answer[131]==1;
}
}
