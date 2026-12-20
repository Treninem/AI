#pragma once
#include "review_fixture_main_ticket.h"
#include <array>
#include <cstddef>
#include <cstdint>
namespace trenvoq_fixture_main_ticket {
using ReadyWire=std::array<uint8_t,128>;
enum class ReadyVerdict : uint8_t { denied, missing, timed_out, invalid, actual_main };
inline std::string hex_wire(const uint8_t *p,std::size_t n) {
	constexpr char digits[]="0123456789abcdef";
	std::string s(2*n,'0');
	for(std::size_t i=0;i<n;++i){s[2*i]=digits[p[i]>>4];s[2*i+1]=digits[p[i]&15];}
	return s;
}
inline bool decode_live_main_packet(const ReadyWire &wire,LiveMainReceipt &out) {
	out={};
	if(wire[0]!='T'||wire[1]!='Q'||wire[2]!='M'||wire[3]!='R'||wire[112]!=1)return false;
	for(std::size_t i=113;i<wire.size();++i)if(wire[i])return false;
	LiveMainReceipt r{};
	for(std::size_t i=0;i<4;++i)r.pid|=std::uint32_t(wire[4+i])<<(8*i);
	for(std::size_t i=0;i<8;++i)r.creation|=std::uint64_t(wire[8+i])<<(8*i);
	if(!r.pid||!r.creation)return false;
	r.nonce=hex_wire(wire.data()+16,32);
	r.candidate_sha=hex_wire(wire.data()+48,32);
	r.target_sha=hex_wire(wire.data()+80,32);
	r.scene="res://main.tscn"; // role code 1, set only by real native scene observer
	out=std::move(r);
	return true;
}
inline ReadyVerdict check_owned_main_packet(const ReadyWire &wire,const ApprovedTicket &ticket,
		std::uint32_t kernel_pid,std::uint64_t kernel_birth) {
	LiveMainReceipt r{};
	if(!decode_live_main_packet(wire,r)||!matches_live_main_claim(ticket,r,kernel_pid,kernel_birth))
		return ReadyVerdict::invalid;
	return ReadyVerdict::actual_main;
}
}
