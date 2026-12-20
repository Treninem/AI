#pragma once
#include "signed_owner_inventory.h"
#include <cstdint>
#include <string>
#include <string_view>

namespace trenvoq_fixture_main_ticket {
struct ApprovedTicket {
	std::string owner_sha,candidate_sha,target_sha,nonce;
};
inline bool parse_after_independent_fixture_signature(std::string_view raw,std::string_view owner_sha,
		std::string_view candidate_sha,std::string_view target_sha,ApprovedTicket &out) {
	out={};
	using namespace trenvoq_owned_bootstrap::owner_inventory;
	Node root;
	if(raw.size()>1024||!StrictJson(raw).parse(root)||!root.keys(7)||
			!root.at("schema").text("trenvoq.fixture-owned-main-ticket.v1")||
			!root.at("scope").text("private-disposable-no-live")||
			!root.at("target_version").text("1.5.0.9")||
			!lower_hex(owner_sha,64)||!lower_hex(candidate_sha,64)||!lower_hex(target_sha,64)||
			owner_sha==candidate_sha||!root.at("owner_sha256").text(owner_sha)||
			!root.at("candidate_sha256").text(candidate_sha)||!root.at("target_manifest_sha256").text(target_sha))return false;
	const auto &nonce=root.at("session_nonce");
	if(nonce.kind!='s'||!lower_hex(nonce.atom,64)||nonce.atom.find_first_not_of('0')==std::string_view::npos)return false;
	out={std::string(owner_sha),std::string(candidate_sha),std::string(target_sha),std::string(nonce.atom)};
	return true;
}

// The ticket cannot assert future runtime PID or birth. Those are learned
// separately when the native parent owns the exact candidate process handle.
struct LiveMainReceipt {
	std::uint32_t pid=0;
	std::uint64_t creation=0;
	std::string nonce,candidate_sha,target_sha,scene;
};
inline bool matches_live_main_claim(const ApprovedTicket &ticket,const LiveMainReceipt &receipt,
		std::uint32_t kernel_pid,std::uint64_t kernel_birth) {
	return kernel_pid!=0 && kernel_birth!=0 && receipt.pid==kernel_pid && receipt.creation==kernel_birth &&
			receipt.nonce==ticket.nonce && receipt.candidate_sha==ticket.candidate_sha &&
			receipt.target_sha==ticket.target_sha && receipt.scene=="res://main.tscn" &&
			trenvoq_owned_bootstrap::owner_inventory::lower_hex(ticket.nonce,64);
}
}
