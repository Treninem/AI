#ifndef TRENVOQ_BOOTSTRAP_LEAF_POLICY_H
#define TRENVOQ_BOOTSTRAP_LEAF_POLICY_H
#include <string_view>

namespace trenvoq_owned_bootstrap {
constexpr std::wstring_view incoming_leaf=L".incoming";
constexpr std::wstring_view helper_leaf=L"TrenvoqManagedDispatcher.exe";
constexpr std::wstring_view fixture_prefix=L"tq-bootstrap-fixture-";

inline bool fixture_directory_leaf(std::wstring_view leaf) {
	if (leaf.size()!=fixture_prefix.size()+32 || leaf.substr(0,fixture_prefix.size())!=fixture_prefix) return false;
	for (wchar_t c : leaf.substr(fixture_prefix.size())) {
		if (!(c>=L'0' && c<=L'9') && !(c>=L'a' && c<=L'f')) return false;
	}
	return true;
}

inline bool allowed_materialization_leaf(std::wstring_view leaf,bool directory,bool create) {
	if (directory) return create && fixture_directory_leaf(leaf);
	return create ? leaf==incoming_leaf : leaf==helper_leaf;
}
} // namespace trenvoq_owned_bootstrap
#endif
