#ifndef TQ_ORDINARY_CORE_ASSET_ROWS_H
#define TQ_ORDINARY_CORE_ASSET_ROWS_H
#include "signed_owner_inventory.h"
namespace trenvoq_owned_bootstrap {
namespace ordinary_core_assets {
inline constexpr std::array<std::string_view,3> path={"AuroraFox.exe",
	"core_runtime/engine/aurorafox-core.gguf","core_runtime/engine/llama-server.exe"};
using Rows=std::array<owner_inventory::Row,3>;
// Rebind only AFTER official bridge signature verification. Do not retain
// views beyond lifetime of its exact bytes/parser nodes; copy at return.
struct FixedRow {std::string hash;uint64_t size=0;};
using FixedRows=std::array<FixedRow,3>;
inline bool unchanged_rows(std::string_view raw,FixedRows &out) {
	out={};
	using namespace owner_inventory;
	Node tree;
	if(!StrictJson(raw).parse(tree)||!tree.keys(5)||!tree.at("version").text("1.5.0.5")||
		!tree.at("channel").text("stable")||tree.at("schema_version").kind!='n'||
		tree.at("schema_version").atom!="2")return false;
	const auto &wrapper=tree.at("windows_components"),&desc=wrapper.at("descriptor");
	if(!wrapper.keys(3)||!desc.keys(8)||!desc.at("schema").text("trenvoq.windows.components.v1")||
		!desc.at("base_version").text("1.5.0.4")||!desc.at("target_version").text("1.5.0.5"))return false;
	const auto read=[](const Node &list,Rows &rows) {
		if(list.kind!='['||list.items.size()!=path.size())return false;
		for(const auto &item:list.items) {
			bool got=false;
			for(unsigned i=0;i<path.size();++i) if(item.at("path").text(path[i])) {
				if(rows[i].second||!row(item,path[i],i==1?4*mib*1024:256*mib,rows[i]))return false;
				got=true;break;
			}
			if(!got)return false;
		}
		return true;
	};
	Rows old{},next{};
	if(!read(wrapper.at("base_files"),old)||!read(desc.at("files"),next)||
		old[0].first==next[0].first||old[1]!=next[1]||old[2]!=next[2])return false;
	for(unsigned i=0;i<path.size();++i)out[i]={std::string(next[i].first),next[i].second};
	return true;
}
}
}
#endif
