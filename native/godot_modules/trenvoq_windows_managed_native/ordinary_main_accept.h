#ifndef TQ_ORDINARY_MAIN_ACCEPT_H
#define TQ_ORDINARY_MAIN_ACCEPT_H
#include "ordinary_committed_main_health_wire.h"

namespace trenvoq_ordinary_main_accept {
// Wire/sequence only. Transport owns Win32 privilege, phase-3 commit and
// lifetime. No operation here authenticates a peer or admits Main.
using namespace trenvoq_probation;
using Wire = trenvoq_ordinary_main_health::Wire;
enum class Status { initial, awaiting_ack, complete, failed };
class Expected {
	friend class ChildSequence;
	friend class ParentSequence;
	Wire health{};
	Wire ack{};
public:
	const Wire &health_frame() const { return health; }
	const Wire &ack_frame() const { return ack; }
	static bool from_phase3(Expected &out,const Challenge &challenge,const Locator &locator,
			uint32_t owner,uint64_t owner_birth,uint32_t child,uint64_t child_birth,std::string_view leaf,
			std::string_view manifest,std::string_view image,uint64_t bytes) {
		out={};
		if(challenge[71]!=3||!main_challenge(challenge,locator,owner,owner_birth,child,child_birth,leaf)||
				!trenvoq_ordinary_main_health::encode(out.health,challenge,manifest,image,bytes))return false;
		out.ack=out.health;
		std::memcpy(out.ack.data(),"TQMA",4);
		out.ack[131]=3;
		return true;
	}
};
class ChildSequence final {
	Status state=Status::initial;
public:
	ChildSequence()=default;
	ChildSequence(const ChildSequence&)=delete;
	ChildSequence& operator=(const ChildSequence&)=delete;
	Status status() const { return state; }
	void disconnect() { state=Status::failed; }
	// Invoke only after bounded exact TQMH write on the already-held pipe.
	bool receipt_written() {
		if(state!=Status::initial) {disconnect();return false;}
		state=Status::awaiting_ack;
		return true;
	}
	// Invoke only after bounded read of exactly one message on the same
	// reciprocal pipe; partial, trailing bytes, EOF and false peer close it.
	bool accept_frame(const Expected &expected,const uint8_t *frame,std::size_t n) {
		if(state!=Status::awaiting_ack||!frame||n!=expected.ack.size()||
				std::memcmp(expected.ack.data(),"TQMA",4)!=0||expected.ack[131]!=3||
				std::memcmp(frame,expected.ack.data(),n)!=0) {disconnect();return false;}
		state=Status::complete;
		return true;
	}
};
// Child only: a fully received, exact phase-3 ACK promotes the bounded
// startup session to continued custody, not to an independently usable grant.
// The native caller still rechecks the verified process, exact open pipe,
// selector and original lease on every use. A lost binding is terminal.
class ChildLifetime final {
	enum class Phase { pending, acknowledged, lost };
	Phase phase=Phase::pending;
public:
	bool live(uint64_t now,uint64_t admission_deadline,bool binding_live) {
		if(phase==Phase::lost)return false;
		if(!binding_live||(phase==Phase::pending&&now>=admission_deadline)) {
			phase=Phase::lost;
			return false;
		}
		return true;
	}
	bool acknowledge(const ChildSequence &receipt,uint64_t now,uint64_t deadline,bool binding_live) {
		if(phase!=Phase::pending||receipt.status()!=Status::complete||!live(now,deadline,binding_live)) {
			phase=Phase::lost;
			return false;
		}
		phase=Phase::acknowledged;
		return true;
	}
};
class ParentSequence final {
	Status state=Status::initial;
public:
	ParentSequence()=default;
	ParentSequence(const ParentSequence&)=delete;
	ParentSequence& operator=(const ParentSequence&)=delete;
	Status status() const { return state; }
	void disconnect() {state=Status::failed;}
	// Caller must verify real child Job/PID/birth, same original held lease
	// and unchanged committed snapshot before reading and again before send.
	bool accept_health(const Expected &expected,const uint8_t *frame,std::size_t n,Wire &out) {
		out={};
		if(state!=Status::initial||!frame||n!=expected.health.size()||
				std::memcmp(expected.health.data(),"TQMH",4)!=0||expected.health[131]!=2||
				std::memcmp(frame,expected.health.data(),n)!=0) {disconnect();return false;}
		out=expected.ack;
		state=Status::awaiting_ack;
		return true;
	}
	bool ack_written() {
		if(state!=Status::awaiting_ack) {disconnect();return false;}
		state=Status::complete;
		return true;
	}
};
}
#endif
