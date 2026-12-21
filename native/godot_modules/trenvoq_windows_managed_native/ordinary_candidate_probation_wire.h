#ifndef TQ_ORDINARY_CANDIDATE_PROBATION_WIRE
#define TQ_ORDINARY_CANDIDATE_PROBATION_WIRE
#include <array>
#include <cstdint>
#include <cstring>
#include <string_view>
namespace trenvoq_probation {
using Locator=std::array<uint8_t,20>;
using Challenge=std::array<uint8_t,104>;
using Receipt=std::array<uint8_t,132>;
inline uint64_t le(const uint8_t *p,unsigned n) {
	uint64_t v=0; for(unsigned i=0;i<n;++i)v|=uint64_t(p[i])<<(8u*i); return v;
}
inline void put(uint8_t *p,uint64_t v,unsigned n) {for(unsigned i=0;i<n;++i)p[i]=uint8_t(v>>(8u*i));}
inline bool nonzero(const uint8_t *p,unsigned n) {for(unsigned i=0;i<n;++i)if(p[i])return true;return false;}
inline bool locator(const Locator &w) {return std::memcmp(w.data(),"TQPL",4)==0&&nonzero(w.data()+4,16);}
inline bool slot(std::string_view s) {
	if(s.size()!=27||s.substr(0,11)!="generation-")return false;
	bool nz=false;for(char c:s.substr(11)){if(c<'0'||c>'9')return false;nz|=c!='0';}return nz;
}
inline bool challenge(const Challenge &w,const Locator &l,uint32_t owner,uint64_t ob,uint32_t child,uint64_t cb,std::string_view g) {
	return locator(l)&&std::memcmp(w.data(),"TQPC",4)==0&&std::memcmp(w.data()+4,l.data()+4,16)==0&&
		owner&&child&&owner!=child&&ob&&cb&&le(w.data()+20,4)==owner&&le(w.data()+24,8)==ob&&
		le(w.data()+32,4)==child&&le(w.data()+36,8)==cb&&slot(g)&&std::memcmp(w.data()+44,g.data(),27)==0&&
		!w[71]&&!nonzero(w.data()+84,20)&&le(w.data()+72,4)>=2&&le(w.data()+72,4)<=8*1024*1024&&
		le(w.data()+76,4)>=2&&le(w.data()+76,4)<=8*1024*1024&&le(w.data()+80,4)>=2&&le(w.data()+80,4)<=16384;
}
inline bool main_locator(const Locator &w) {
	return std::memcmp(w.data(),"TQGL",4)==0&&nonzero(w.data()+4,16);
}
inline bool main_challenge(const Challenge &w,const Locator &l,uint32_t owner,uint64_t ob,uint32_t child,
		uint64_t cb,std::string_view g) {
	if(!main_locator(l)||std::memcmp(w.data(),"TQGC",4)!=0||(w[71]!=2&&w[71]!=3)||
			!le(w.data()+84,8)||le(w.data()+84,8)>0x7ffffffcu||(le(w.data()+84,8)&3u)||
			nonzero(w.data()+92,12))return false;
	auto probation_w=w;auto probation_l=l;
	std::memcpy(probation_w.data(),"TQPC",4); probation_w[71]=0;
	for(unsigned i=84;i<92;++i)probation_w[i]=0;
	std::memcpy(probation_l.data(),"TQPL",4);
	return challenge(probation_w,probation_l,owner,ob,child,cb,g);
}
inline bool hex(uint8_t *out,std::string_view s) {
	if(s.size()!=64)return false;
	auto digit=[](char c){return c>='0'&&c<='9'?c-'0':c>='a'&&c<='f'?c-'a'+10:-1;};
	for(unsigned i=0;i<32;++i){const int a=digit(s[2*i]),b=digit(s[2*i+1]);if(a<0||b<0)return false;out[i]=uint8_t((a<<4)|b);}
	return true;
}
inline bool receipt(Receipt &out,const Challenge &w,std::string_view manifest,std::string_view exe,uint64_t bytes) {
	out={};
	if(!bytes||bytes>256u*1024u*1024u||!hex(out.data()+32,manifest)||!hex(out.data()+64,exe)){out={};return false;}
	std::memcpy(out.data(),"TQPR",4);std::memcpy(out.data()+4,w.data()+4,16);
	std::memcpy(out.data()+20,w.data()+32,12);put(out.data()+96,bytes,8);
	std::memcpy(out.data()+104,w.data()+44,27);out[131]=1;return true;
}
}
#endif
