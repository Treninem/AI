#pragma once
// Private client side of the existing RetainedCacheEndpoint TQW2/TQS2 wire.
// This codec is NOT approval. Only a native owner that already authenticated
// a signed bundle, installed image, fixed peer and real retained lease may
// eventually construct this on its exact private duplex transport. No
// Godot binding, process startup, paths, local files or product readiness.
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <string_view>
#include <vector>

namespace trenvoq_retained_cache_wire {

using Nonce = std::array<std::uint8_t,32>;
using Bytes = std::vector<std::uint8_t>;
inline constexpr std::size_t manifest_max=8u*1024u*1024u, piece_max=65536u;
enum class Operation : std::uint32_t { begin=1, offset=2, append=3, finish=4, close=5 };

inline void put(std::uint8_t *buf,std::uint64_t value,std::size_t count) {
	for(std::size_t i=0;i<count;++i)buf[i]=std::uint8_t(value>>(i*8u));
}
inline std::uint64_t get(const std::uint8_t *buf,std::size_t count) {
	std::uint64_t out=0;
	for(std::size_t i=0;i<count;++i)out|=std::uint64_t(buf[i])<<(i*8u);
	return out;
}
inline bool digest(std::string_view value) {
	return value.size()==64&&std::all_of(value.begin(),value.end(),[](char c){
		return (c>='0'&&c<='9')||(c>='a'&&c<='f');
	});
}

// Pipe interface: write_exact/read_exact, close_request (write-side half-close),
// response_eof, abort. All five are native bounded operations on already owned
// handles. EOF/abort are not delegated to an arbitrary service or script.
template<class Pipe> class Client {
	Pipe &pipe;
	const Nonce nonce;
	std::uint32_t sequence=1;
	enum class State { initial, open, settled, refused } state=State::initial;

	bool refuse() {
		if(state==State::initial||state==State::open)pipe.abort();
		if(state!=State::settled)state=State::refused;
		return false;
	}
	bool call(Operation op,const Bytes &body,std::uint64_t &value,bool closing=false) {
		if(sequence>65536||(!closing&&sequence==65536)||body.empty()||
				!std::any_of(nonce.begin(),nonce.end(),[](auto n){return n!=0;}))return refuse();
		std::array<std::uint8_t,48> h{};
		std::memcpy(h.data(),"TQW2",4);
		put(h.data()+4,sequence,4);
		put(h.data()+8,static_cast<std::uint32_t>(op),4);
		put(h.data()+12,body.size(),4);
		std::copy(nonce.begin(),nonce.end(),h.begin()+16);
		if(!pipe.write_exact(h.data(),h.size())||!pipe.write_exact(body.data(),body.size())||
				(closing&&!pipe.close_request()))return refuse();
		std::array<std::uint8_t,56> reply{};
		if(!pipe.read_exact(reply.data(),reply.size())||std::memcmp(reply.data(),"TQS2",4)!=0||
				get(reply.data()+4,4)!=sequence||get(reply.data()+8,4)!=static_cast<std::uint32_t>(op)||
				get(reply.data()+12,4)!=0||!std::equal(nonce.begin(),nonce.end(),reply.begin()+16))
			return refuse();
		value=get(reply.data()+48,8);
		if((op!=Operation::offset&&value!=0)||value>std::uint64_t(std::numeric_limits<std::int64_t>::max())||
				(closing&&!pipe.response_eof()))return refuse();
		++sequence;
		return true;
	}
	bool indexed(Operation op,std::string_view sha,int index,std::int64_t &offset) {
		if(state!=State::open||!digest(sha)||index<0||index>255)return refuse();
		Bytes body(68);
		std::copy(sha.begin(),sha.end(),body.begin());
		put(body.data()+64,std::uint32_t(index),4);
		std::uint64_t result=0;
		if(!call(op,body,result))return false;
		offset=std::int64_t(result);
		return true;
	}

public:
	Client(Pipe &p,const Nonce &challenge):pipe(p),nonce(challenge){}
	Client(const Client&)=delete;
	Client&operator=(const Client&)=delete;
	~Client() { if(state==State::initial||state==State::open)refuse(); }

	bool begin(const std::uint8_t *manifest,std::size_t length,const std::uint8_t *signature,std::size_t signature_size) {
		if(state!=State::initial||!manifest||length<2||length>manifest_max||!signature||signature_size!=512)
			return refuse();
		Bytes payload(length+516);
		put(payload.data(),length,4);
		std::memcpy(payload.data()+4,manifest,length);
		std::memcpy(payload.data()+4+length,signature,signature_size);
		std::uint64_t value=0;
		if(!call(Operation::begin,payload,value))return false;
		state=State::open;
		return true;
	}
	bool offset(std::string_view sha,int index,std::int64_t &value) { return indexed(Operation::offset,sha,index,value); }
	bool finish(std::string_view sha,int index) { std::int64_t ignored=0;return indexed(Operation::finish,sha,index,ignored); }
	bool append(std::string_view sha,int index,std::int64_t offset,const std::uint8_t *bytes,std::size_t size) {
		if(state!=State::open||!digest(sha)||index<0||index>255||offset<0||!bytes||!size||size>piece_max)
			return refuse();
		Bytes payload(76+size);
		std::copy(sha.begin(),sha.end(),payload.begin());
		put(payload.data()+64,std::uint32_t(index),4);
		put(payload.data()+68,std::uint64_t(offset),8);
		std::memcpy(payload.data()+76,bytes,size);
		std::uint64_t value=0;
		return call(Operation::append,payload,value);
	}
	bool close(bool complete) {
		if(state!=State::open)return refuse();
		// Incomplete requests can never produce a positive close result.
		if(!complete) {
			refuse();
			return false;
		}
		std::uint64_t value=0;
		if(!call(Operation::close,Bytes{1},value,true))return false;
		state=State::settled;
		return true;
	}
};

} // namespace trenvoq_retained_cache_wire
