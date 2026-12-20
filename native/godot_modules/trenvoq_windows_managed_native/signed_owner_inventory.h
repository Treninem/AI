#ifndef TRENVOQ_WINDOWS_SIGNED_OWNER_INVENTORY_H
#define TRENVOQ_WINDOWS_SIGNED_OWNER_INVENTORY_H
#include "detached_dispatcher_descriptor.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <map>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace trenvoq_owned_bootstrap {
namespace owner_inventory {
// Restrictive JSON subset. JSON::parse alone discards duplicate object members.
// All keys and security-relevant strings are unescaped printable ASCII; escaped
// ancillary values are checked lexically and retained raw, never interpreted.
struct Node {
	char kind=0;
	std::string_view atom;
	std::map<std::string,Node> fields;
	std::vector<Node> items;
	const Node &at(std::string_view key) const {
		static const Node empty;
		const auto found=fields.find(std::string(key));
		return found==fields.end()?empty:found->second;
	}
	bool text(std::string_view s) const { return kind=='s' && atom==s; }
	bool keys(size_t n) const { return kind=='{' && fields.size()==n; }
};
inline bool digit(char c) { return c>='0' && c<='9'; }
inline bool lower_hex(std::string_view s,size_t n) {
	return s.size()==n && std::all_of(s.begin(),s.end(),[](char c){ return digit(c) || (c>='a' && c<='f'); });
}
inline std::string folded(std::string_view s) {
	std::string out(s);
	for (char &c:out) if (c>='A' && c<='Z') c=static_cast<char>(c-'A'+'a');
	return out;
}
class StrictJson {
	std::string_view in;
	size_t pos=0, count=0;
	void ws(){ while(pos<in.size() && (in[pos]==' '||in[pos]=='\n'||in[pos]=='\r'||in[pos]=='\t')) ++pos; }
	char next() { ws(); return pos<in.size()?in[pos]:'\0'; }
	bool take(char c) { if(next()!=c)return false; ++pos;return true; }
	bool str(std::string_view &out,bool key) {
		if (!take('"')) return false;
		const auto begin=pos;
		while (pos<in.size()) {
			const auto c=static_cast<unsigned char>(in[pos++]);
			if (c=='"') { out=in.substr(begin,pos-begin-1); return !key || (!out.empty() && out.size()<=128); }
			if (c<0x20 || c>0x7e || pos-begin>65536) return false;
			if (c!='\\') continue;
			if (key || pos>=in.size()) return false;
			const char e=in[pos++];
			if (e=='u') {
				if (in.size()-pos<4) return false;
				for(unsigned j=0;j<4;++j){ const auto k=in[pos++]; if(!digit(k)&&!(k>='a'&&k<='f')&&!(k>='A'&&k<='F'))return false; }
				// Canonical envelopes use literal ASCII, not escaped scalar aliases.
				return false;
			}
			if (std::string_view("\\\"/bfnrt").find(e)==std::string_view::npos) return false;
		}
		return false;
	}
	bool val(Node &out,unsigned depth) {
		if(depth>32 || ++count>100000) return false;
		const char c=next();
		if(c=='{' || c=='[') {
			++pos; out.kind=c;
			const char end=c=='{'?'}':']';
			if(take(end))return true;
			std::map<std::string,bool> names;
			do {
				Node child;
				if(c=='{'){
					std::string_view key;
					if(!str(key,true)||!names.emplace(folded(key),true).second||!take(':')||!val(child,depth+1))return false;
					out.fields.emplace(std::string(key),std::move(child));
				} else {
					if(!val(child,depth+1))return false;
					out.items.emplace_back(std::move(child));
				}
				if(take(end))return true;
			} while(take(','));
			return false;
		}
		if(c=='"'){out.kind='s';return str(out.atom,false);}
		for(auto literal:{std::string_view("true"),std::string_view("false"),std::string_view("null")}) {
			if(in.substr(pos,literal.size())==literal){out.kind='l';pos+=literal.size();return true;}
		}
		out.kind='n'; const auto begin=pos;
		if(c=='-')++pos;
		if(pos>=in.size() || !digit(in[pos]))return false;
		if(in[pos]=='0')++pos;
		else while(pos<in.size()&&digit(in[pos]))++pos;
		// Release metadata never needs exponent/fraction aliases.
		out.atom=in.substr(begin,pos-begin);
		return out.atom.size()<=20;
	}
public:
	explicit StrictJson(std::string_view bytes):in(bytes){}
	bool parse(Node &out){return in.size()>=2 && in.size()<=8u*1024u*1024u&&val(out,0)&&out.kind=='{'&&next()=='\0'&&pos==in.size();}
};
inline uint64_t positive(const Node &v,uint64_t limit) {
	uint64_t n=0;if(v.kind!='n'||v.atom.empty()||v.atom[0]=='0')return 0;
	for(char c:v.atom){if(!digit(c)||n>limit/10)return 0;n=n*10+uint64_t(c-'0');if(n>limit)return 0;}
	return n;
}
inline bool version_after_05(std::string_view input) {
	std::array<unsigned,4> ver{};
	for(unsigned i=0;i<4;++i){
		const auto d=input.find('.');
		if ((i==3)!=(d==std::string_view::npos)) return false;
		const auto p=input.substr(0,d);
		if(p.empty()||p.size()>5||(p.size()>1&&p.front()=='0'))return false;
		for(char c:p){if(!digit(c))return false;ver[i]=ver[i]*10+unsigned(c-'0');}
		if(ver[i]>65535)return false;
		if(i<3)input.remove_prefix(d+1);
	}
	return ver>std::array<unsigned,4>{1,5,0,5};
}
constexpr uint64_t mib=1024u*1024u;
inline constexpr std::array<std::string_view,3> paths={"AuroraFox.exe","api/install_api.ps1","computer/install_computer.ps1"};
using Row=std::pair<std::string_view,uint64_t>;
// Exact row bytes extracted only after the parent holds both authenticated
// catalogs and has matched the current installed image. This is data for a
// native re-pin, not a launch or readiness capability.
struct CandidateRows {
	struct Item { std::string sha; uint64_t size=0; };
	std::array<Item,3> rows{};
	std::string manifest;
	std::string version;
};
inline bool row(const Node &n,std::string_view path,uint64_t limit,Row &out) {
	const auto &hash=n.at("sha256");
	const auto size=positive(n.at("size"),limit);
	if(!n.keys(3)||!n.at("path").text(path)||hash.kind!='s'||!lower_hex(hash.atom,64)||!size)return false;
	out={hash.atom,size}; return true;
}
// Structural phase only. Digest/length values must come from the already-held
// current PE and exact authenticated target bytes; no paths or locators escape.
inline bool matches(std::string_view bridge,std::string_view target,const DetachedDispatcherDescriptor &bound,
		std::string_view exact_target_sha,std::string_view installed_sha,uint64_t installed_size,CandidateRows *successor=nullptr) {
	if(successor)*successor={};
	Node b,t;
	if(!StrictJson(bridge).parse(b)||!StrictJson(target).parse(t)||!b.at("channel").text("stable")||
			!b.at("version").text("1.5.0.5")||!t.at("channel").text("stable")||
			t.at("schema_version").kind!='n'||t.at("schema_version").atom!="2"||
			!version_after_05(bound.target_version)||!t.at("version").text(bound.target_version)||
			exact_target_sha!=bound.manifest_sha256 || installed_sha!=bound.bridge_sha256) return false;
	const auto &desc=b.at("windows_components").at("descriptor");
	const auto &legacy=desc.at("files");
	Row old;
	// Only the approved EXE-only legacy bridge: no model/profile/helper rows.
	if(!desc.at("schema").text("trenvoq.windows.components.v1")||!desc.at("base_version").text("1.5.0.4")||
			!desc.at("target_version").text("1.5.0.5")||legacy.kind!='['||legacy.items.size()!=1||
			!row(legacy.items[0],paths[0],256*mib,old)||old.first!=installed_sha||old.second!=installed_size)return false;
	const auto &m=t.at("windows_managed");
	const auto &files=m.at("managed_files");
	const auto &commit=m.at("target_commit");
	if(!m.keys(7)||!m.at("schema").text("trenvoq.windows.managed.v2")||
			!m.at("layout").text("trenvoq.windows.managed-core.v1")||!m.at("target_version").text(bound.target_version)||
			!m.at("min_compatible_version").text("1.5.0.5")||commit.kind!='s'||!lower_hex(commit.atom,40)||
			files.kind!='['||files.items.size()!=3)return false;
	std::array<Row,3> seen{};
	for(const auto &item:files.items){
		const auto &key=item.at("path");bool accepted=false;
		for(unsigned i=0;i<paths.size();++i) if(key.text(paths[i])){
			if(seen[i].second||!row(item,paths[i],(i==0?256:8)*mib,seen[i]))return false;
			accepted=true;break;
		}
		if(!accepted)return false;
	}
	if(seen[0].first==old.first)return false;
	std::map<std::string_view,uint64_t> expected;
	for(const auto &r:seen){
		const auto put=expected.emplace(r.first,r.second);
		if(!put.second && put.first->second!=r.second)return false;
	}
	const auto &blobs=m.at("blobs");
	if(!blobs.keys(expected.size()))return false;
	for(const auto &r:expected)if(blobs.at(r.first).kind!='{')return false;
	if(successor) {
		for(std::size_t i=0;i<seen.size();++i) {
			successor->rows[i].sha=seen[i].first;
			successor->rows[i].size=seen[i].second;
		}
		successor->manifest=exact_target_sha;
		successor->version=bound.target_version;
	}
	return true;
}
} // namespace owner_inventory
} // namespace trenvoq_owned_bootstrap
#endif
