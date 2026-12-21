#pragma once
#include "ordinary_probation_wire.h"
#include <string>
#include <string_view>

namespace trenvoq_ordinary_selector {
using Digest=trenvoq_ordinary_probation::Digest;
using Leaf=trenvoq_ordinary_probation::Leaf;
enum class Phase { trial,known_good };
struct Record {
	Phase phase=Phase::trial;
	Digest previous{},next{};
	Leaf slot{};
};
inline constexpr std::string_view header="TQ_GENERATION_SELECTOR_1";
inline constexpr std::string_view prior_root="root-1.5.0.5";
inline constexpr std::wstring_view metadata_leaf=L"selector-metadata";
inline constexpr std::array<std::wstring_view,6> catalog_leaves={
	L"bridge.json",L"bridge.sig",L"target.json",L"target.sig",L"role.json",L"role.sig"
};
inline constexpr std::size_t limit=255;
inline bool valid(const Record &r) {
	return (r.phase==Phase::trial||r.phase==Phase::known_good)&&
			trenvoq_ordinary_probation::nonzero(r.previous)&&trenvoq_ordinary_probation::nonzero(r.next)&&
			r.previous!=r.next&&trenvoq_ordinary_probation::valid_leaf(r.slot);
}
inline std::string digest_hex(const Digest &value) {
	constexpr char hex[]="0123456789abcdef";
	std::string out(value.size()*2,'0');
	for(std::size_t i=0;i<value.size();++i) {
		out[i*2]=hex[value[i]>>4];out[i*2+1]=hex[value[i]&15];
	}
	return out;
}
inline bool digest(std::string_view value,Digest &out) {
	out={};
	if(value.size()!=64)return false;
	const auto nibble=[](char c){return c>='0'&&c<='9'?c-'0':c>='a'&&c<='f'?10+c-'a':-1;};
	for(unsigned i=0;i<32;++i) {
		const int l=nibble(value[i*2]),r=nibble(value[i*2+1]);
		if(l<0||r<0)return false;
		out[i]=uint8_t(l*16+r);
	}
	return trenvoq_ordinary_probation::nonzero(out);
}
inline std::string encode(const Record &r) {
	if(!valid(r))return {};
	return std::string(header)+"\n"+(r.phase==Phase::trial?"trial":"known-good")+"\n"+
			std::string(prior_root)+"\n"+digest_hex(r.previous)+"\n"+std::string(r.slot.begin(),r.slot.end())+
			"\n"+digest_hex(r.next)+"\n";
}
inline bool decode(std::string_view input,Record &out) {
	out={};
	if(input.empty()||input.size()>limit)return false;
	std::array<std::string_view,6> lines{};
	auto walk=input;
	for(auto &part:lines) {
		const auto end=walk.find('\n');
		if(end==std::string_view::npos)return false;
		part=walk.substr(0,end);walk.remove_prefix(end+1);
	}
	if(!walk.empty()||lines[0]!=header||lines[2]!=prior_root||lines[4].size()!=Leaf{}.size())return false;
	Record result;
	if(lines[1]=="trial")result.phase=Phase::trial;
	else if(lines[1]=="known-good")result.phase=Phase::known_good;
	else return false;
	if(!digest(lines[3],result.previous)||!digest(lines[5],result.next))return false;
	std::copy(lines[4].begin(),lines[4].end(),result.slot.begin());
	if(!valid(result)||encode(result)!=input)return false;
	out=result;return true;
}
inline bool same_pair(const Record &a,const Record &b) { return a.previous==b.previous&&a.next==b.next&&a.slot==b.slot; }
}
